
## [3.1.20](https://github.com/bigstack-oss/cubecos/releases/tag/v3.1.20-rc3) - 2026-12-10

### <!-- 0 -->:rocket: New Features

#### Account

- An advisor console account with a fixed uid ([#1480](https://github.com/bigstack-oss/cubecos/pull/1480)) by [@traviswu-bigstack](https://github.com/traviswu-bigstack)

#### Advisor

- Verify the agent artifact before it runs ([083be75](https://github.com/bigstack-oss/cubecos/commit/083be75ebd80be8a59c90ba59f4865b4b9d39fcd)) by [@traviswu-bigstack](https://github.com/traviswu-bigstack)
- Keep the tunnel up, and prefer the driver's cluster id ([#1386](https://github.com/bigstack-oss/cubecos/pull/1386), [refs #1356](https://github.com/bigstack-oss/cubecos/issues/1356)) by [@traviswu-bigstack](https://github.com/traviswu-bigstack)

#### Appfw

- Move ospurge into the caracal venv ([85eceda](https://github.com/bigstack-oss/cubecos/commit/85eceda1535f165ced8e05e249687fe94f9ffaac)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)

#### Barbican

- Upgrade barbican from openstack antelope to caracal ([a574ad6](https://github.com/bigstack-oss/cubecos/commit/a574ad6d1870c08c9d8c30cf2c77e0e658c76c9b), [refs #632](https://github.com/bigstack-oss/cubecos/issues/632)) by [@SekiXu](https://github.com/SekiXu)
- Follow caracal's database group for the connection URI ([#1374](https://github.com/bigstack-oss/cubecos/pull/1374), [refs #632](https://github.com/bigstack-oss/cubecos/issues/632)) by [@SekiXu](https://github.com/SekiXu)

#### Ceph

- Build the ceph python bindings for the caracal venv too ([755bba6](https://github.com/bigstack-oss/cubecos/commit/755bba6426d5496c127684e8135e50e3673455fe)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)
- Gate the cluster-wide upgrade step on the whole OSD tier ([3de0f9a](https://github.com/bigstack-oss/cubecos/commit/3de0f9a6ad243342bd702167c3d3d6573942dfae)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)
- Non-destructive helpers to spot and remount a damaged OSD ([726d174](https://github.com/bigstack-oss/cubecos/commit/726d174e4c420f4f0b798bfc20bfab8befde51db)) by [@traviswu-bigstack](https://github.com/traviswu-bigstack)
- Bind the mgr prometheus endpoint per daemon, and export perf counters ([9b3f295](https://github.com/bigstack-oss/cubecos/commit/9b3f295e1ad65b86256ae05b61e644c4a90400d8)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)
- Add the device tier SDK layer -- create, update, delete, list ([397815a](https://github.com/bigstack-oss/cubecos/commit/397815a9655aace942b7cd07e07fb78c5532fdae), [refs #840](https://github.com/bigstack-oss/cubecos/issues/840)) by [@SekiXu](https://github.com/SekiXu)
- Keep the cache switch off registered device tier pools ([#1451](https://github.com/bigstack-oss/cubecos/pull/1451), [refs #840](https://github.com/bigstack-oss/cubecos/issues/840)) by [@SekiXu](https://github.com/SekiXu)
- Register a device tier, and report where Ceph and the registry differ ([4566b0d](https://github.com/bigstack-oss/cubecos/commit/4566b0da07934fc17a9ba196d7bb8c7f3059c5a2)) by [@SekiXu](https://github.com/SekiXu)
- Add the storage device tier CLI ([c37282c](https://github.com/bigstack-oss/cubecos/commit/c37282c8422e4af17e9443ce528978063f55eae6)) by [@SekiXu](https://github.com/SekiXu)

#### Cinder

- Upgrade cinder from openstack antelope to caracal ([1a9c41d](https://github.com/bigstack-oss/cubecos/commit/1a9c41dd6544921de77f008a2f819f9c7b95583e)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)
- Migrate the sample configs to cinder 24.5.0 ([11795a0](https://github.com/bigstack-oss/cubecos/commit/11795a0561b475759421f269b2a0907560eba7a1)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)
- Declare the device tier registry tuning ([008d473](https://github.com/bigstack-oss/cubecos/commit/008d4732c2f838e0c135518bc0f8d3528bbca973), [refs #840](https://github.com/bigstack-oss/cubecos/issues/840)) by [@SekiXu](https://github.com/SekiXu)
- Carry device tiers through the external_storage policy ([aefb24d](https://github.com/bigstack-oss/cubecos/commit/aefb24d45fdae179f0227d71406cea2b3e187f9a), [refs #840](https://github.com/bigstack-oss/cubecos/issues/840)) by [@SekiXu](https://github.com/SekiXu)
- Generate a storage backend for each registered device tier ([57f18be](https://github.com/bigstack-oss/cubecos/commit/57f18beb484ced9aa6d776527fdf192260bde872), [refs #840](https://github.com/bigstack-oss/cubecos/issues/840)) by [@SekiXu](https://github.com/SekiXu)
- Keep registered device tiers off the volume type sweep ([7e89242](https://github.com/bigstack-oss/cubecos/commit/7e892426fdf1f0d52d9d117174b9fb7692b03490), [refs #840](https://github.com/bigstack-oss/cubecos/issues/840)) by [@SekiXu](https://github.com/SekiXu)
- Add the write end of the device tier registry ([d2e8837](https://github.com/bigstack-oss/cubecos/commit/d2e8837b71b81e26c14ebf1c14be78701de097e5)) by [@SekiXu](https://github.com/SekiXu)

#### Cli

- Add 'agent preflight_report' to show the zero-touch preflight result ([#1278](https://github.com/bigstack-oss/cubecos/pull/1278)) by [@traviswu-bigstack](https://github.com/traviswu-bigstack)
- Advisor enroll, status and verify ([6d128c9](https://github.com/bigstack-oss/cubecos/commit/6d128c9ca639a8f4655ec4edab96baad95a84725)) by [@traviswu-bigstack](https://github.com/traviswu-bigstack)

#### Cluster

- Add the MetricsDb service for prometheus and thanos ([dfac483](https://github.com/bigstack-oss/cubecos/commit/dfac4835ad61d50edfd33a809bf66cd9a4c42e35)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)

#### Cyborg

- Upgrade cyborg from openstack antelope to caracal ([e27ceec](https://github.com/bigstack-oss/cubecos/commit/e27ceec207a6829e19ec7d025868253672c6dbd8), [refs #633](https://github.com/bigstack-oss/cubecos/issues/633)) by [@SekiXu](https://github.com/SekiXu)
- Pin the caracal privsep helper for cyborg ([a589d6c](https://github.com/bigstack-oss/cubecos/commit/a589d6c6e62d33965c402567a2f86b55bd3ed4f6), [refs #633](https://github.com/bigstack-oss/cubecos/issues/633)) by [@SekiXu](https://github.com/SekiXu)

#### Designate

- Upgrade designate from openstack antelope to caracal ([cc7e146](https://github.com/bigstack-oss/cubecos/commit/cc7e146be550e6d1b942418fdada790a5af7490b), [refs #634](https://github.com/bigstack-oss/cubecos/issues/634)) by [@SekiXu](https://github.com/SekiXu)
- Re-derive the console script patches for caracal ([#1375](https://github.com/bigstack-oss/cubecos/pull/1375), [refs #634](https://github.com/bigstack-oss/cubecos/issues/634)) by [@SekiXu](https://github.com/SekiXu)

#### Elk

- Upgrade Filebeat and Auditbeat from 9.2.3 to 9.5.2 ([83094ed](https://github.com/bigstack-oss/cubecos/commit/83094ed111d9da04d061685a920f7195eb9b6e5c)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)

#### Git

- Opt-out flag so a node keeps its uncommitted rootfs changes ([a219af1](https://github.com/bigstack-oss/cubecos/commit/a219af15db41ffa7ac90a024f68e2032221744c0), [closes #1306](https://github.com/bigstack-oss/cubecos/issues/1306)) by [@traviswu-bigstack](https://github.com/traviswu-bigstack)

#### Glance

- Upgrade glance from openstack antelope to caracal ([b778bb4](https://github.com/bigstack-oss/cubecos/commit/b778bb4be40a6336e7077bc9af077f2c65de8449)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)
- Migrate the sample configs to glance 28.2.0 ([7523796](https://github.com/bigstack-oss/cubecos/commit/7523796dc9e78c7e55745c0ce169abdda8c27a35)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)

#### Gpu

- Carve vGPUs of different framebuffer sizes on one SR-IOV card ([a4ac748](https://github.com/bigstack-oss/cubecos/commit/a4ac74877d2755871e422be7cad87707aaac19f2), [refs #1316](https://github.com/bigstack-oss/cubecos/issues/1316)) by [@SekiXu](https://github.com/SekiXu)
- Give hex_cli the GPU resource list, profile and set commands ([#1461](https://github.com/bigstack-oss/cubecos/pull/1461), [refs #827](https://github.com/bigstack-oss/cubecos/issues/827)) by [@SekiXu](https://github.com/SekiXu)
- Record a card's framebuffer so a pgpu can still report it ([#1463](https://github.com/bigstack-oss/cubecos/pull/1463), [refs #1424](https://github.com/bigstack-oss/cubecos/issues/1424)) by [@SekiXu](https://github.com/SekiXu)
- Report the device profile of every pgpu card on a node ([7bbced6](https://github.com/bigstack-oss/cubecos/commit/7bbced648347a2e1880f18234b6f0ea11bc2caaf), [refs #818](https://github.com/bigstack-oss/cubecos/issues/818)) by [@SekiXu](https://github.com/SekiXu)
- Create a pgpu card's device profile without asking cyborg ([b04ae88](https://github.com/bigstack-oss/cubecos/commit/b04ae88961c6620b0925f253f6b2552348c8830f), [refs #818](https://github.com/bigstack-oss/cubecos/issues/818)) by [@SekiXu](https://github.com/SekiXu)
- Give a pgpu card its device profile when it is carved ([abfe160](https://github.com/bigstack-oss/cubecos/commit/abfe160b5c4b8bdd3afd72971b9c9a894ec8ec91), [refs #818](https://github.com/bigstack-oss/cubecos/issues/818)) by [@SekiXu](https://github.com/SekiXu)
- Add a per-card device_profile_ensure to the gpu CLI ([#1487](https://github.com/bigstack-oss/cubecos/pull/1487), [refs #818](https://github.com/bigstack-oss/cubecos/issues/818)) by [@SekiXu](https://github.com/SekiXu)

#### Grafana

- Move the ceph storage panels onto prometheus ([0a87b84](https://github.com/bigstack-oss/cubecos/commit/0a87b84c2cf7beb308b1b1ffac77185829726ded)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)
- Rebuild the instance dashboards on prometheus ([7c35b41](https://github.com/bigstack-oss/cubecos/commit/7c35b4104f9713470b057d1cf67c6b8c268438f9)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)

#### Haproxy

- Expose haproxy's own prometheus exporter ([3c5dbb2](https://github.com/bigstack-oss/cubecos/commit/3c5dbb2a306859d031852393f00444d281ee06a1)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)

#### Health

- Check and repair prometheus and thanos ([79cd5fb](https://github.com/bigstack-oss/cubecos/commit/79cd5fb0f2896a116829bcc3f809d052cada9b47)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)
- Check and repair thanos store gateway and compactor ([fe9b623](https://github.com/bigstack-oss/cubecos/commit/fe9b623a96ca9036e8b55bceb82d1511ca43bea2)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)
- Read API reachability from blackbox, not monasca ([3883a5b](https://github.com/bigstack-oss/cubecos/commit/3883a5b1a25a215010303fdee773d7a21ef0cfcd)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)

#### Heat

- Add the caracal config sample and refresh the generator input ([f3f2828](https://github.com/bigstack-oss/cubecos/commit/f3f28281a9079f89109c79bea755439a7d5f54e0)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)
- Move heat into the openstack caracal venv ([c09aac6](https://github.com/bigstack-oss/cubecos/commit/c09aac6481f50a3032192a79a37e279fe67ebc73)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)

#### Heavyfs

- Retire the antelope venv and the python 3.10 it ran on ([97d06e1](https://github.com/bigstack-oss/cubecos/commit/97d06e1042316712ccca0da5a3e58ce556bf271b)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)

#### Horizon

- Dump the octavia policy namespace from the caracal venv ([7951ba4](https://github.com/bigstack-oss/cubecos/commit/7951ba4932a4d9a01f3cc4e5f7487823356de9c4)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)
- Move the dashboard and its eight plugins into the caracal venv ([6454744](https://github.com/bigstack-oss/cubecos/commit/64547445af19b36a9a38f63d31a3f95182fde116), [refs #636](https://github.com/bigstack-oss/cubecos/issues/636)) by [@SekiXu](https://github.com/SekiXu)

#### Influxdb

- Make retention tunable, and cut the default from 364d to 14d ([7e7e3c5](https://github.com/bigstack-oss/cubecos/commit/7e7e3c5b593b8d6690c3817c938b9248f68809c4)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)
- Expose influxdb on mgmt ip and vip, not the wildcard ([2593a0c](https://github.com/bigstack-oss/cubecos/commit/2593a0c5dd388f15505612b528c0d5c60ede6d20)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)

#### Instance

- Collect the full per-instance metric surface ([2305973](https://github.com/bigstack-oss/cubecos/commit/230597326d6b3422e8b24a817f87a2486bc7d90b)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)

#### Ironic

- Add the caracal config samples and refresh the generator input ([f8bc20b](https://github.com/bigstack-oss/cubecos/commit/f8bc20b266de0e66aceb22ad2b79f9dfd406eab2)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)
- Move ironic and ironic-inspector into the openstack caracal venv ([825162e](https://github.com/bigstack-oss/cubecos/commit/825162e9c0f0e99c4a04fecbe6bdcaeb474a44e3)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)
- Enable ironic's service-role elevated access for caracal secure RBAC ([#1377](https://github.com/bigstack-oss/cubecos/pull/1377)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)

#### Kafka

- Raise existing topics to the target replication factor ([7de9cc0](https://github.com/bigstack-oss/cubecos/commit/7de9cc0b34f4bb05298e73a5e928b8b5bede3ce7), [refs #672](https://github.com/bigstack-oss/cubecos/issues/672)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)

#### Kapacitor

- Re-source the VM alert templates off monasca ([ee3047d](https://github.com/bigstack-oss/cubecos/commit/ee3047de4bebe2cd29750915bb1e4bca7b723967)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)
- Upgrade to 1.8.6, from the signed repo, pinned ([#1468](https://github.com/bigstack-oss/cubecos/pull/1468)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)

#### Keycloak

- Take the statefulset down before a cross-version upgrade ([51e0a89](https://github.com/bigstack-oss/cubecos/commit/51e0a8956d4cd4f9cca472364f761afb1891b368)) by [@SekiXu](https://github.com/SekiXu)

#### Keystone

- Upgrade keystone from openstack antelope to caracal ([3e1bc8d](https://github.com/bigstack-oss/cubecos/commit/3e1bc8d189d72380ba4904c9e84c85f84fd87679)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)
- Migrate the sample configs to keystone 25.0.0 ([247e94a](https://github.com/bigstack-oss/cubecos/commit/247e94a5693eba06eba2ae9655dbc48cf8ff792d)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)

#### Logstash

- Upgrade Logstash from 9.2.3 to 9.3.8 ([3b5fc9a](https://github.com/bigstack-oss/cubecos/commit/3b5fc9a4f6bd886cd610e4c38c112d7757a04917)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)
- Install the opensearch index templates from hex_config ([38bdef5](https://github.com/bigstack-oss/cubecos/commit/38bdef56840607cdcc27d49ce6b7ca5a5f1cfd50)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)
- Upgrade Logstash from 9.3.8 to 9.5.2 ([2db3926](https://github.com/bigstack-oss/cubecos/commit/2db39263eb7919a02c2ef33c1260be459aa576ff)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)

#### Manila

- Regenerate the config sample and generator input for caracal ([abbd787](https://github.com/bigstack-oss/cubecos/commit/abbd7872bb6441e12a4ccb83a25af8cb300566d6)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)
- Move manila into the openstack caracal venv ([270d200](https://github.com/bigstack-oss/cubecos/commit/270d200f890ec37146c8c9d35eea4dd6cb88d7d6)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)
- Pin the privsep helper to the caracal venv ([1d3eaea](https://github.com/bigstack-oss/cubecos/commit/1d3eaea60750b05c3fb0f49f0cb31d2fbbf2e5d8)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)
- Rebuild the service image and source it from app-image/caracal ([cc52acc](https://github.com/bigstack-oss/cubecos/commit/cc52acc9438658dfdaa1c42532ad127a7cbfc946)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)

#### Mariadb

- Bump mariadb from 10.6.x to 10.11.x for openstack caracal ([48a9533](https://github.com/bigstack-oss/cubecos/commit/48a9533487fa96d7b00df0b72896962570813b4d)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)

#### Masakari

- Add the caracal config samples and generator inputs ([6dbe336](https://github.com/bigstack-oss/cubecos/commit/6dbe3361f16bb1176bdf7ff53793030f5b18201b), [refs #639](https://github.com/bigstack-oss/cubecos/issues/639)) by [@SekiXu](https://github.com/SekiXu)
- Upgrade masakari from openstack antelope to caracal ([754f738](https://github.com/bigstack-oss/cubecos/commit/754f7388fd2d5b8b44d3dbd3b0b33fb00d7ec79a), [refs #639](https://github.com/bigstack-oss/cubecos/issues/639)) by [@SekiXu](https://github.com/SekiXu)
- Pin the caracal privsep helper for masakari-monitors ([17b4b6c](https://github.com/bigstack-oss/cubecos/commit/17b4b6c1757d86e1a2fadd9032a5160d432e72db), [refs #639](https://github.com/bigstack-oss/cubecos/issues/639)) by [@SekiXu](https://github.com/SekiXu)

#### Monasca

- Remove monasca from the build ([32f2ec4](https://github.com/bigstack-oss/cubecos/commit/32f2ec4ecc392e7efa21b2055510cfc3a9e0a9d7)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)
- Drop the monasca surface from hex_sdk ([72b24fa](https://github.com/bigstack-oss/cubecos/commit/72b24fa235058931491fa0bbe06dbb8c72e143fb)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)

#### Network

- Recover a bond whose LACP aggregator has lost sync ([0fd7cb0](https://github.com/bigstack-oss/cubecos/commit/0fd7cb0fd07166dd8bba48395565f1cf41da5a97)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)

#### Neutron

- Upgrade OVN to 24.03 + OVS 3.3 for the Caracal hop ([#1281](https://github.com/bigstack-oss/cubecos/pull/1281)) by [@traviswu-bigstack](https://github.com/traviswu-bigstack)
- Upgrade neutron from openstack antelope to caracal ([c830073](https://github.com/bigstack-oss/cubecos/commit/c83007302a51af4f3251897e41bebe64ad416ba8)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)
- Migrate the sample configs to neutron 24.2.2 ([7c63588](https://github.com/bigstack-oss/cubecos/commit/7c635887eb8c100ffdfeb5cbb553c1455f126e1f)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)
- Carry the OVN 23.03 central beside 24.03 for the 3.1.10 -> 3.1.20 roll ([1d06f75](https://github.com/bigstack-oss/cubecos/commit/1d06f7514ef5f1d28629eee05460075aeca28ae0)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)

#### Nova

- Upgrade nova and placement from openstack antelope to caracal ([e11812e](https://github.com/bigstack-oss/cubecos/commit/e11812e3e3df1e0843e682d2f2ec361b913f1305)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)
- Migrate the sample configs to nova 29.4.0 and placement 11.0.1 ([a7f9579](https://github.com/bigstack-oss/cubecos/commit/a7f95797cdb585fb111c8e67a9ba5292c4ee6877)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)
- Libvirt config support for vcpu hotplug ceiling and DIMM devices ([f699fa9](https://github.com/bigstack-oss/cubecos/commit/f699fa92b1234d47002ca390d199561d8dd25b47)) by [@traviswu-bigstack](https://github.com/traviswu-bigstack)
- Boot instances with default-on live-resize headroom ([56325c8](https://github.com/bigstack-oss/cubecos/commit/56325c8c8c92b6490a56ce6f68d5fc71311ad5af)) by [@traviswu-bigstack](https://github.com/traviswu-bigstack)
- Libvirt live_resize — DIMM hot-add then vCPU grow, memory-first rollback ([a177d93](https://github.com/bigstack-oss/cubecos/commit/a177d938ec5e1dd40c9b9dbd88c6a22810c5d395)) by [@traviswu-bigstack](https://github.com/traviswu-bigstack)
- Live_resize_instance compute execution + RPC ([3821696](https://github.com/bigstack-oss/cubecos/commit/3821696c42b5f267287775479f15688327848d62)) by [@traviswu-bigstack](https://github.com/traviswu-bigstack)
- Conductor live-resize task — claim local or migrate-then-resize ([e7708fd](https://github.com/bigstack-oss/cubecos/commit/e7708fdacfd84d31e901498f6d840a93c49a8100)) by [@traviswu-bigstack](https://github.com/traviswu-bigstack)
- Live-resize server action, admin-only policy, quota-checked ([0a44d2c](https://github.com/bigstack-oss/cubecos/commit/0a44d2cc3976f26f7e56d5bdf8925e165ed0e18d)) by [@traviswu-bigstack](https://github.com/traviswu-bigstack)
- Live-resize tunables rendered into nova.conf [cube] section ([36665a7](https://github.com/bigstack-oss/cubecos/commit/36665a7214bd695e865ab59e8f764b3917cb539b)) by [@traviswu-bigstack](https://github.com/traviswu-bigstack)
- Make nested virt (vmx/svm) opt-in via tuning ([#1365](https://github.com/bigstack-oss/cubecos/pull/1365)) by [@traviswu-bigstack](https://github.com/traviswu-bigstack)
- Drop the antelope privsep helper now that nothing resolves it ([882bbc5](https://github.com/bigstack-oss/cubecos/commit/882bbc537dadd6b359af11cfb21ee57d8198eaf6), [refs #639](https://github.com/bigstack-oss/cubecos/issues/639)) by [@SekiXu](https://github.com/SekiXu)
- Record the real hotplug ceiling and expose a resize plan ([2c7c9a1](https://github.com/bigstack-oss/cubecos/commit/2c7c9a1359ffc8ab0ebcc4384c5ae4c161392b76)) by [@traviswu-bigstack](https://github.com/traviswu-bigstack)
- Single cube-resize action with explicit mode consent ([4294277](https://github.com/bigstack-oss/cubecos/commit/4294277b0119482fc8d7a8d9e11b68f40ff26b9e)) by [@traviswu-bigstack](https://github.com/traviswu-bigstack)
- Let an image-backed instance grow its root disk live ([488bdc6](https://github.com/bigstack-oss/cubecos/commit/488bdc6621104c961c1462a46cc3731e89712cb5)) by [@traviswu-bigstack](https://github.com/traviswu-bigstack)

#### Octavia

- Regenerate the config sample and generator input for caracal ([beda24e](https://github.com/bigstack-oss/cubecos/commit/beda24ea006e966ae700dfdf665b7cbb42f02796)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)
- Rebase the carried python patches onto caracal ([2a514e7](https://github.com/bigstack-oss/cubecos/commit/2a514e71ab7bf90bd00a9a0b03fba0c78a66b321)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)
- Move octavia into the openstack caracal venv ([646a5fd](https://github.com/bigstack-oss/cubecos/commit/646a5fda0731f13229c6c2185f70a2f56c55d90a)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)
- Source the amphora image from app-image/caracal ([30bfb8b](https://github.com/bigstack-oss/cubecos/commit/30bfb8bfb7b64cf0c53d7dd425aea87122dabee1)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)

#### Opensearch

- Upgrade OpenSearch and Dashboards to 3.8.0 ([e44ed2d](https://github.com/bigstack-oss/cubecos/commit/e44ed2dc575e8d8d0218b8382ccdf36ba88b473a), [closes #644](https://github.com/bigstack-oss/cubecos/issues/644)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)

#### Openstack

- Move the osc cli and its eight plugin clients into the caracal venv ([c3af073](https://github.com/bigstack-oss/cubecos/commit/c3af07379d13ae73d6a87a01e743b501344f3e3e), [refs #636](https://github.com/bigstack-oss/cubecos/issues/636)) by [@SekiXu](https://github.com/SekiXu)

#### Ovn

- Keep a carried 23.03 central running on an upgraded control node ([0d363d1](https://github.com/bigstack-oss/cubecos/commit/0d363d1d4598cbee1dc9d1c78c3e79b1e1c63446)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)
- Move the central to 24.03 in one step once every chassis runs it ([#1552](https://github.com/bigstack-oss/cubecos/pull/1552)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)

#### Pacemaker

- Run thanos-compact as a cluster singleton ([4bf4840](https://github.com/bigstack-oss/cubecos/commit/4bf4840b62f0ab8ecb8dc72c10765ece21478daa)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)

#### Prometheus

- Move to the 3.13 LTS line from EPEL ([07540b2](https://github.com/bigstack-oss/cubecos/commit/07540b23496769e4f646739d24dbccbe5c64fc4e), [refs #672](https://github.com/bigstack-oss/cubecos/issues/672)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)
- Configure and run thanos on the control nodes ([0c21542](https://github.com/bigstack-oss/cubecos/commit/0c21542bc620a6d99c6b7af64bba9aa59eb7fd7a), [refs #672](https://github.com/bigstack-oss/cubecos/issues/672)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)
- Make retention tunable, 30d with a 5GiB size cap ([a0cd64c](https://github.com/bigstack-oss/cubecos/commit/a0cd64ca75cc992dfb04c505774272bb78d56a6a)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)
- Ship metrics to ceph rgw s3 via thanos ([57f6ebd](https://github.com/bigstack-oss/cubecos/commit/57f6ebd320dd95c604b0592e1380282563f8e322)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)
- Generate per-node exporter scrape targets ([053236b](https://github.com/bigstack-oss/cubecos/commit/053236b99a45dbaf4be46d1e9fd7ebba275f1f30)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)
- Configure and scrape the phase 1 exporters ([33e5923](https://github.com/bigstack-oss/cubecos/commit/33e5923b437a045772909e21c5ea5ee2e97f1d26)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)

#### Rabbitmq

- Upgrade rabbitmq from 3.10 to 3.11 ([d8359f4](https://github.com/bigstack-oss/cubecos/commit/d8359f4d6c58a4c70109316eceab3fd66555deb7)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)
- Enable the shipped prometheus plugin and scrape it ([998a120](https://github.com/bigstack-oss/cubecos/commit/998a120458ca3da4a7533cc2fb393e01febd9368)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)

#### Swift

- Move python-swiftclient to the caracal venv ([#1381](https://github.com/bigstack-oss/cubecos/pull/1381), [refs #642](https://github.com/bigstack-oss/cubecos/issues/642)) by [@SekiXu](https://github.com/SekiXu)

#### Telegraf

- Upgrade to 1.30.3 and build from the upstream tag ([3b77383](https://github.com/bigstack-oss/cubecos/commit/3b77383f8c2c5fe05d563038b99e691bf08ca565), [closes #647](https://github.com/bigstack-oss/cubecos/issues/647)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)

#### Thanos

- Package the thanos sidecar and querier ([e8f841a](https://github.com/bigstack-oss/cubecos/commit/e8f841a9d14e0b5e398b06d899e007c2165926d1), [refs #672](https://github.com/bigstack-oss/cubecos/issues/672)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)
- Add store gateway and compactor units ([48848a1](https://github.com/bigstack-oss/cubecos/commit/48848a180538c1964009d4d1477c655cdd4daf12)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)
- Add sdk_thanos module for object store setup ([1f7dd5d](https://github.com/bigstack-oss/cubecos/commit/1f7dd5d5a33f36940864a947e39c2f73d31c0f5a)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)

#### Watcher

- Upgrade watcher from openstack antelope to caracal ([#1395](https://github.com/bigstack-oss/cubecos/pull/1395), [refs #643](https://github.com/bigstack-oss/cubecos/issues/643)) by [@SekiXu](https://github.com/SekiXu)
- Move the decision engine off monasca onto prometheus ([9dc3a69](https://github.com/bigstack-oss/cubecos/commit/9dc3a690dbd1fb8ec97a9481f46a50b4b2b7497d)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)
- Supply per-instance metrics as a node_exporter textfile ([6cd568c](https://github.com/bigstack-oss/cubecos/commit/6cd568c7fa4975ed37f96441c250899e50c3a3e6)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)

### <!-- 1 -->:bug: Bug fixes

#### Advisor

- Enrol as the cluster, from a control node only ([#1359](https://github.com/bigstack-oss/cubecos/pull/1359), [refs #1356](https://github.com/bigstack-oss/cubecos/issues/1356)) by [@traviswu-bigstack](https://github.com/traviswu-bigstack)
- Rate-limit the agent unit's journal output ([#1432](https://github.com/bigstack-oss/cubecos/pull/1432)) by [@traviswu-bigstack](https://github.com/traviswu-bigstack)

#### Api

- Give cube-cos-api its own rgw identity instead of admin's ([21e47d7](https://github.com/bigstack-oss/cubecos/commit/21e47d71c7e749a8c71fc8c657c04e6886e92d1b)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)

#### Bootstrap

- Bound every console write so a dead console can't stall the roll ([d5621be](https://github.com/bigstack-oss/cubecos/commit/d5621be4f40cde444c3971c6eecc7803dc1c5ec7), [closes #1303](https://github.com/bigstack-oss/cubecos/issues/1303)) by [@traviswu-bigstack](https://github.com/traviswu-bigstack)
- Bound the two remaining console pipelines ([a23a3cf](https://github.com/bigstack-oss/cubecos/commit/a23a3cfe690a27b1a6b04b5688cec95b33180d2d)) by [@traviswu-bigstack](https://github.com/traviswu-bigstack)
- Drop the cold-boot cluster stop ([#1806](https://github.com/bigstack-oss/cubecos/pull/1806), [closes #1805](https://github.com/bigstack-oss/cubecos/issues/1805)) by [@traviswu-bigstack](https://github.com/traviswu-bigstack)

#### Build

- Let a failed image mirror fail the build ([951f860](https://github.com/bigstack-oss/cubecos/commit/951f8609670d93d4a42369e98645b09571b31cad), [closes #1346](https://github.com/bigstack-oss/cubecos/issues/1346)) by [@traviswu-bigstack](https://github.com/traviswu-bigstack)
- Stamp the registry stage so a resumed build re-copies ([#1349](https://github.com/bigstack-oss/cubecos/pull/1349), [refs #1346](https://github.com/bigstack-oss/cubecos/issues/1346)) by [@traviswu-bigstack](https://github.com/traviswu-bigstack)
- Install sdk_advisor.sh into the image ([#1355](https://github.com/bigstack-oss/cubecos/pull/1355)) by [@traviswu-bigstack](https://github.com/traviswu-bigstack)
- Keep the appctl lfs payload out of the clone timeout ([#1419](https://github.com/bigstack-oss/cubecos/pull/1419)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)
- Stop rebuilding phone-home-agent and shell image on no-change runs ([#1509](https://github.com/bigstack-oss/cubecos/pull/1509)) by [@traviswu-bigstack](https://github.com/traviswu-bigstack)
- Stop repacking the ceph-csi image bundle on no-change runs ([7381362](https://github.com/bigstack-oss/cubecos/commit/7381362df3c31ddd65877e291ece3b45e5fe8c65)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)

#### Ceph

- Verify and retry min_size after ceph_adjust_pool_size ([#1333](https://github.com/bigstack-oss/cubecos/pull/1333)) by [@leechienpang](https://github.com/leechienpang)
- Enforce the CLI timeout and move MDS placement off the boot path ([1507bcd](https://github.com/bigstack-oss/cubecos/commit/1507bcdd0705d1b2f0bb777459cec2f14871bfc4)) by [@traviswu-bigstack](https://github.com/traviswu-bigstack)
- Keep the ganesha grace-DB membership the roll depends on ([4919256](https://github.com/bigstack-oss/cubecos/commit/4919256cb1eb438a686e88abb8f54d03296ebd3c), [closes #1311](https://github.com/bigstack-oss/cubecos/issues/1311)) by [@traviswu-bigstack](https://github.com/traviswu-bigstack)
- Lift the poweroff I/O pause before the boot needs storage ([c4d5700](https://github.com/bigstack-oss/cubecos/commit/c4d57007b34c72516d7aef3b4fb4513b9c17ab15)) by [@traviswu-bigstack](https://github.com/traviswu-bigstack)
- Bound the per-OSD compact so it cannot wedge a node's bootstrap ([9b1c8bd](https://github.com/bigstack-oss/cubecos/commit/9b1c8bd2dda05311ddab2b45af878435d91df863), [closes #1329](https://github.com/bigstack-oss/cubecos/issues/1329)) by [@traviswu-bigstack](https://github.com/traviswu-bigstack)
- Keep the bluestore cache ratios summable under reef ([ce11426](https://github.com/bigstack-oss/cubecos/commit/ce114260b78428ad4b98d04f0bfe2aaf4f6e0c99)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)
- Bring ceph daemons up in the documented upgrade order ([7ffe91b](https://github.com/bigstack-oss/cubecos/commit/7ffe91be527eb87ddc109dcd78415b79f9b33085)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)
- Drop the mon-quorum wait, gate finalize on an upgrade marker ([590dee6](https://github.com/bigstack-oss/cubecos/commit/590dee6074f9ecbbe8fe13594ed2d6ae4851e8a6)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)
- Drop the unreferenced gate helpers, short-circuit leave_rolling ([0be5cea](https://github.com/bigstack-oss/cubecos/commit/0be5cea9cfa148c641bc0ea2dc9878a8fd5c44ea)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)
- Stop finalizing on the CommitCheck false path ([42bfb9b](https://github.com/bigstack-oss/cubecos/commit/42bfb9b3399ce3a79a984d917d14498a9b3e0b86)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)
- Consolidate release finalization into Commit(), on every node ([#1387](https://github.com/bigstack-oss/cubecos/pull/1387)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)
- Stop create_map discarding an OSD when udev loses a /dev link ([e79f89b](https://github.com/bigstack-oss/cubecos/commit/e79f89bfd020cc4d721eea9106fb93be65ef2255)) by [@traviswu-bigstack](https://github.com/traviswu-bigstack)
- Decide "new OSD" from the disk, not from a directory ([#1399](https://github.com/bigstack-oss/cubecos/pull/1399)) by [@traviswu-bigstack](https://github.com/traviswu-bigstack)
- Give a tiered pool its own arm in ceph_pool_replicate_set ([298de29](https://github.com/bigstack-oss/cubecos/commit/298de29d36e9d013a074e88d2c9f2d391b3ab341), [refs #840](https://github.com/bigstack-oss/cubecos/issues/840)) by [@SekiXu](https://github.com/SekiXu)
- Stop ceph_adjust_pgs budgeting a tiered pool as an unknown pool ([12dda5c](https://github.com/bigstack-oss/cubecos/commit/12dda5cec8a4592b6d5142ea6fe80274324ecd21), [refs #840](https://github.com/bigstack-oss/cubecos/issues/840)) by [@SekiXu](https://github.com/SekiXu)
- Size a tiered pool from its base pool, not from the cache pool ([88c834c](https://github.com/bigstack-oss/cubecos/commit/88c834c0bbc1d3a6e69aeca9d725dbc5825aa484), [refs #840](https://github.com/bigstack-oss/cubecos/issues/840)) by [@SekiXu](https://github.com/SekiXu)
- Remove the per-group CRUSH rule once no pool is left using it ([20d78a3](https://github.com/bigstack-oss/cubecos/commit/20d78a39a3370655f1189466d6bdf95acdbfcc50), [refs #840](https://github.com/bigstack-oss/cubecos/issues/840)) by [@SekiXu](https://github.com/SekiXu)
- Stop ceph_osd_get_cache_size filtering the cache OSDs by device class ([#1445](https://github.com/bigstack-oss/cubecos/pull/1445), [refs #840](https://github.com/bigstack-oss/cubecos/issues/840)) by [@SekiXu](https://github.com/SekiXu)
- Retire the influx mgr module on upgraded clusters ([904f0c7](https://github.com/bigstack-oss/cubecos/commit/904f0c7995551e4d3fb1772c56e3159b728b22c8)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)
- Drop the inherited cluster-wide mgr prometheus address ([91b6f76](https://github.com/bigstack-oss/cubecos/commit/91b6f761b132eb132d096974be8e6dc43dc42d07)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)
- Gate device tier changes on redundancy, not on HEALTH_OK ([05cc21f](https://github.com/bigstack-oss/cubecos/commit/05cc21f89e792424275993e9c49f96163cebf6e7)) by [@SekiXu](https://github.com/SekiXu)
- Keep registry values out of a shell, and out of another tier's objects ([e247169](https://github.com/bigstack-oss/cubecos/commit/e247169c50ad892d0595557c1203aa6eb852bbeb)) by [@SekiXu](https://github.com/SekiXu)
- Decide device tier ownership from reads that succeeded ([#1458](https://github.com/bigstack-oss/cubecos/pull/1458)) by [@SekiXu](https://github.com/SekiXu)
- Read the lists tier list is built from once, and check them ([5cc3d63](https://github.com/bigstack-oss/cubecos/commit/5cc3d637f26231fbccf92345a159023526034b65), [closes #1476](https://github.com/bigstack-oss/cubecos/issues/1476)) by [@SekiXu](https://github.com/SekiXu)
- Do not touch an OSD whose current device class could not be read ([03b6b3f](https://github.com/bigstack-oss/cubecos/commit/03b6b3ffda3f378f2de8cb2db3db226ffd724199), [closes #1473](https://github.com/bigstack-oss/cubecos/issues/1473)) by [@SekiXu](https://github.com/SekiXu)
- Report what the device tier create unwind could not remove ([70df5eb](https://github.com/bigstack-oss/cubecos/commit/70df5eb9e31010114ab09a5079656baa3043da75), [closes #1474](https://github.com/bigstack-oss/cubecos/issues/1474)) by [@SekiXu](https://github.com/SekiXu)
- Put the registry entry back when a device tier delete cannot finish ([53e163c](https://github.com/bigstack-oss/cubecos/commit/53e163cbf84a7f9f81202ddca6ea54b9a384852f), [closes #1475](https://github.com/bigstack-oss/cubecos/issues/1475)) by [@SekiXu](https://github.com/SekiXu)
- Refuse the two reserved device tier names before anything is built ([#1477](https://github.com/bigstack-oss/cubecos/pull/1477), [closes #1472](https://github.com/bigstack-oss/cubecos/issues/1472)) by [@SekiXu](https://github.com/SekiXu)
- Stop a timed-out recovery wait reporting the update as failed ([3546d7d](https://github.com/bigstack-oss/cubecos/commit/3546d7d0950ed7d8789f08643576628267051b58), [closes #1465](https://github.com/bigstack-oss/cubecos/issues/1465)) by [@SekiXu](https://github.com/SekiXu)
- Bring the OSDs back in when promote/demote outlast their wait ([af3f5d4](https://github.com/bigstack-oss/cubecos/commit/af3f5d4dda65ce9ec7a6a4c72f07d553fc4f7c33), [closes #1466](https://github.com/bigstack-oss/cubecos/issues/1466)) by [@SekiXu](https://github.com/SekiXu)
- Stop a device tier update rebalancing the whole cluster ([784ccf0](https://github.com/bigstack-oss/cubecos/commit/784ccf088a33fd73583d688f35cc2a27e32d0115), [closes #1464](https://github.com/bigstack-oss/cubecos/issues/1464)) by [@SekiXu](https://github.com/SekiXu)
- Stop promote/demote marking the OSD out to change its class ([#1489](https://github.com/bigstack-oss/cubecos/pull/1489), [closes #1488](https://github.com/bigstack-oss/cubecos/issues/1488)) by [@SekiXu](https://github.com/SekiXu)

#### Cephcsi

- Keep the image-tag guard working on GNU tar 1.35 ([cdd1487](https://github.com/bigstack-oss/cubecos/commit/cdd14879bd3ad43f78e171f38a237a2efcd6df1d)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)
- Correct the --wildcards rationale, and fail closed per chart ([e43ea92](https://github.com/bigstack-oss/cubecos/commit/e43ea921b0ea21b3c70e66d19c7489ba0adf2f26)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)

#### Cinder

- Escalate privsep through the caracal venv helper ([391974a](https://github.com/bigstack-oss/cubecos/commit/391974a9c1e7705bace70d4a25427d1f9f3cbe5e)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)
- Keep the Dell SC Series backend loadable on Caracal ([3eb4dc6](https://github.com/bigstack-oss/cubecos/commit/3eb4dc66c6a8afe285c1b203ba73a1647a526b97)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)
- Opt upgraded clusters' SC backends into the unsupported-driver gate ([95653e6](https://github.com/bigstack-oss/cubecos/commit/95653e60eb243b141c42621ed4652057b013fc93)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)
- Give a generated Ceph backend the deferred deletion setting ([881587d](https://github.com/bigstack-oss/cubecos/commit/881587de338a919b13c46ca28e7d1aa73472d735), [refs #840](https://github.com/bigstack-oss/cubecos/issues/840)) by [@SekiXu](https://github.com/SekiXu)
- Reject a device tier name this module cannot safely use ([#1446](https://github.com/bigstack-oss/cubecos/pull/1446), [refs #840](https://github.com/bigstack-oss/cubecos/issues/840)) by [@SekiXu](https://github.com/SekiXu)
- Keep an NFS volume's format in step with its active file ([086d0f9](https://github.com/bigstack-oss/cubecos/commit/086d0f9cb38b1d86cbbb6ca26ca48f12534d6f8e)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)
- Carry upstream fixes for qcow2 images in an NFS glance store ([952d44b](https://github.com/bigstack-oss/cubecos/commit/952d44b525d25b7120d5f01929da97080cf7a90f)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)
- Carry upstream fix for cloning an image-volume on NFS ([72271d4](https://github.com/bigstack-oss/cubecos/commit/72271d4a1e5fe37f4c930c9a5e7bf242955e8df8)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)
- Let the NetApp driver reach an ONTAP with a self-signed certificate ([#1644](https://github.com/bigstack-oss/cubecos/pull/1644)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)

#### Cluster

- Restore recorded VMs even when health repair is opted out ([845e4ec](https://github.com/bigstack-oss/cubecos/commit/845e4ec08450507cfc98e4264c1650c7d75a37ac)) by [@traviswu-bigstack](https://github.com/traviswu-bigstack)
- Gate the health monitors during a planned cluster stop ([146d90f](https://github.com/bigstack-oss/cubecos/commit/146d90fbdf7cae909443451d8c49db79e049bd36)) by [@traviswu-bigstack](https://github.com/traviswu-bigstack)
- Complete a planned stop instead of abandoning it ([c455aba](https://github.com/bigstack-oss/cubecos/commit/c455abaceb0f741d3f2200bf07bbafcef3a07445), [closes #1330](https://github.com/bigstack-oss/cubecos/issues/1330)) by [@traviswu-bigstack](https://github.com/traviswu-bigstack)
- Compare the real hostname in cube_remote_cluster_check ([2395bcd](https://github.com/bigstack-oss/cubecos/commit/2395bcdf3ce40e083453910ef4b2603082157191)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)
- Drop monasca-persister from the cluster recreate stop list ([992194a](https://github.com/bigstack-oss/cubecos/commit/992194afa720ea10f8115acedf0d9d49c7710d73)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)

#### Cubesys

- Keep the operator opt-out markers across an upgrade ([e43757d](https://github.com/bigstack-oss/cubecos/commit/e43757daeaf576842c4973bcb8828a02a2903a83)) by [@traviswu-bigstack](https://github.com/traviswu-bigstack)

#### Cyborg

- Report only the cards hex assigned to passthrough ([#1341](https://github.com/bigstack-oss/cubecos/pull/1341), [refs #1262](https://github.com/bigstack-oss/cubecos/issues/1262)) by [@SekiXu](https://github.com/SekiXu)
- Install the policy file under the name cyborg looks for ([9dbca03](https://github.com/bigstack-oss/cubecos/commit/9dbca0374515ecbe20f2e71d3f8863dcb65cd2b8), [refs #633](https://github.com/bigstack-oss/cubecos/issues/633)) by [@SekiXu](https://github.com/SekiXu)

#### Docker

- Retry skopeo pulls so a transient blob read cannot fail the build ([9192f82](https://github.com/bigstack-oss/cubecos/commit/9192f82afc5bf1a15bc4dd9384c251fd44fabf24)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)

#### Elk

- Verify the logstash tarball before unpacking it into the image ([f490a58](https://github.com/bigstack-oss/cubecos/commit/f490a5849298aeb196ed6c125fa08a7b1d3913cb)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)
- Stop shipping the dead Elasticsearch 7.x OSS repo ([b04426b](https://github.com/bigstack-oss/cubecos/commit/b04426bbbfd8a9891207a24894c214693c4a81aa)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)

#### Elk,kafka

- Verify tarballs with gpgv, which needs no gpg-agent ([#1388](https://github.com/bigstack-oss/cubecos/pull/1388)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)

#### Glance

- Escalate privsep through the caracal venv helper ([#1339](https://github.com/bigstack-oss/cubecos/pull/1339)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)
- Stop the cinder store truncating an NFS image-volume ([e48ebed](https://github.com/bigstack-oss/cubecos/commit/e48ebed97e8cc1f07cee38b1f656d0abc8a0b042), [closes #1260](https://github.com/bigstack-oss/cubecos/issues/1260), [refs #1217](https://github.com/bigstack-oss/cubecos/issues/1217)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)

#### Gpu

- Make each generated Nova PCI alias identify its own vGPU profile ([63f594f](https://github.com/bigstack-oss/cubecos/commit/63f594f7b1c9551ce7972f8511c675591d9cf3d2), [refs #1316](https://github.com/bigstack-oss/cubecos/issues/1316)) by [@SekiXu](https://github.com/SekiXu)
- Stop a failed sriovVgpu apply from leaving a carve nothing has ([9f10860](https://github.com/bigstack-oss/cubecos/commit/9f108600c0ab86608aec26efcb10a3311bf1daaf), [refs #1316](https://github.com/bigstack-oss/cubecos/issues/1316)) by [@SekiXu](https://github.com/SekiXu)
- Stop hiding a failed nvidia-smi probe behind exit 0 ([#1340](https://github.com/bigstack-oss/cubecos/pull/1340), [closes #1247](https://github.com/bigstack-oss/cubecos/issues/1247)) by [@SekiXu](https://github.com/SekiXu)
- Resolve a card's PCI address when nvidia-smi cannot see it ([b072aac](https://github.com/bigstack-oss/cubecos/commit/b072aac2c238b0826a71dd26dfe058df0c15de14), [closes #1459](https://github.com/bigstack-oss/cubecos/issues/1459)) by [@SekiXu](https://github.com/SekiXu)
- Stop one unresolvable card from blocking gpu.conf for the node ([#1462](https://github.com/bigstack-oss/cubecos/pull/1462), [closes #1460](https://github.com/bigstack-oss/cubecos/issues/1460)) by [@SekiXu](https://github.com/SekiXu)
- Stop nvidia-smi's error sentence being returned as a PCI address ([61c0b28](https://github.com/bigstack-oss/cubecos/commit/61c0b281cccf4d19fa1ea2861ffb56e1978412bb)) by [@SekiXu](https://github.com/SekiXu)
- Stop a node with no visible card listing a phantom GPU ([#1491](https://github.com/bigstack-oss/cubecos/pull/1491)) by [@SekiXu](https://github.com/SekiXu)

#### Grafana

- Move to 12.4, the supported end of the 12.x line ([2bdd543](https://github.com/bigstack-oss/cubecos/commit/2bdd5432ca70da94adc9d2b07004bd82e410a986), [refs #699](https://github.com/bigstack-oss/cubecos/issues/699)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)
- Migrate the pie charts off the removed Angular plugin ([316a513](https://github.com/bigstack-oss/cubecos/commit/316a51353cdf3772f095948c3cb7341687cd44f5), [refs #699](https://github.com/bigstack-oss/cubecos/issues/699)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)

#### Haproxy

- Route /prometheus at the thanos queriers on HA ([8278d9d](https://github.com/bigstack-oss/cubecos/commit/8278d9d7f14022b58f13bcfe2f5f3aa2ada5167f), [refs #672](https://github.com/bigstack-oss/cubecos/issues/672)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)
- Emit the influxdb sections last, not mid-frontend ([#1442](https://github.com/bigstack-oss/cubecos/pull/1442), [refs #1442](https://github.com/bigstack-oss/cubecos/issues/1442)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)
- Reach the ceph mgr prometheus endpoint on the address it binds ([03e837f](https://github.com/bigstack-oss/cubecos/commit/03e837f5f202e17fe9da037fab619236577c155c)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)

#### Health

- Report instance-HA off, an unbound hm0 port and load balancers in ERROR ([35b3349](https://github.com/bigstack-oss/cubecos/commit/35b334905e6d29bed56bd54b30069443b270d25d)) by [@traviswu-bigstack](https://github.com/traviswu-bigstack)
- Stop manila reporting share down on every multi-backend cluster ([21bbee2](https://github.com/bigstack-oss/cubecos/commit/21bbee29a647e2525cec0e4079b6dbd93db1553a), [closes #1317](https://github.com/bigstack-oss/cubecos/issues/1317)) by [@traviswu-bigstack](https://github.com/traviswu-bigstack)
- Detect a damaged OSD, and stop repairing it by restart loop ([d3ceae1](https://github.com/bigstack-oss/cubecos/commit/d3ceae154bcd558daf77391bb23007c14e1ea44c)) by [@traviswu-bigstack](https://github.com/traviswu-bigstack)
- Stop force-disabling ceph_osd detection on every boot ([#1331](https://github.com/bigstack-oss/cubecos/pull/1331)) by [@traviswu-bigstack](https://github.com/traviswu-bigstack)
- Bound the boot-path waits and drop the blocking cluster check ([#1406](https://github.com/bigstack-oss/cubecos/pull/1406)) by [@traviswu-bigstack](https://github.com/traviswu-bigstack)
- Bound the mysql datadir copy the repair takes ([39ea5d6](https://github.com/bigstack-oss/cubecos/commit/39ea5d6e06d49feb0e85de23e75eef25eb86615e), [refs #672](https://github.com/bigstack-oss/cubecos/issues/672)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)
- Only repair galera when a node is truly down, not merely absent ([43f13df](https://github.com/bigstack-oss/cubecos/commit/43f13df40f98074b1cb336d99f9dae54f6def7cd)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)
- Restart only the mariadb nodes that need it, not the whole tier ([d6220bd](https://github.com/bigstack-oss/cubecos/commit/d6220bdbe835146b90986a23769455e14233101b)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)
- Take the mysql datadir safety copy once per repair, not per attempt ([a304f26](https://github.com/bigstack-oss/cubecos/commit/a304f26597129dd69cd11547540f11fc5d2fe3c3)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)
- Stop the ceph-mgr repair from resurrecting the influx module ([a8217da](https://github.com/bigstack-oss/cubecos/commit/a8217da5ce40665cfe4c40d10ffdcf15f7dc2960)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)
- Drop monasca from the openstack core service array ([db44275](https://github.com/bigstack-oss/cubecos/commit/db4427504309c53ee34426ffacdd7e33510f5d36)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)
- Stop a chatty health check from voiding the whole services document ([794d883](https://github.com/bigstack-oss/cubecos/commit/794d883fc817a0998aed441ba5cf0a14c57aae5b)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)
- Put heat's stderr redirect on the command that writes to stderr ([0f83130](https://github.com/bigstack-oss/cubecos/commit/0f831306eb9afbff46ac1be14a90287e41c653fe)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)
- Restart compute neutron agents only on computes that finished bring-up ([3a9b10c](https://github.com/bigstack-oss/cubecos/commit/3a9b10c76ef9733bb2bfb9f2c90ffdd39e67add6)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)
- Skip moderators in the kapacitor check and repair ([0e2d87c](https://github.com/bigstack-oss/cubecos/commit/0e2d87cf93f7f4507efbf14db752e64a38225d0e), [refs #1758](https://github.com/bigstack-oss/cubecos/issues/1758)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)

#### Heat

- Write auth_uri, not www_authenticate_uri, for heat's own keystone groups ([#1376](https://github.com/bigstack-oss/cubecos/pull/1376)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)

#### Heavyfs

- Pin AccuracySec, or hourly rotation is only hourly on average ([3c18f9c](https://github.com/bigstack-oss/cubecos/commit/3c18f9c66a21e8379f60062504088ccc020fc32c), [refs #1192](https://github.com/bigstack-oss/cubecos/issues/1192), [refs #672](https://github.com/bigstack-oss/cubecos/issues/672)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)
- Install bash-completion, which left the image with the openstackclient rpm ([c998545](https://github.com/bigstack-oss/cubecos/commit/c998545c90bc7cc47824f62e1e871ac868d5eaec)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)

#### Horizon

- Dump each service's policy defaults from its own venv's dashboard ([5ed7ef2](https://github.com/bigstack-oss/cubecos/commit/5ed7ef2b7c10a685b5f5863ce56967f54051cbf2)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)
- Make ALLOWED_HOSTS a list, as django 4.2 requires ([#1404](https://github.com/bigstack-oss/cubecos/pull/1404)) by [@SekiXu](https://github.com/SekiXu)

#### Influxdb

- Raise TimeoutStartSec past the per-start series rebuild ([66c6875](https://github.com/bigstack-oss/cubecos/commit/66c68755f6019b59f313c1e0e06d16e8a93ccfc9)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)
- Point the repo at the key that actually signs the packages ([b256120](https://github.com/bigstack-oss/cubecos/commit/b25612081abe944318e8c88acf78c3cb4427ce73)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)
- Set retention duration and shard duration in one statement ([#1592](https://github.com/bigstack-oss/cubecos/pull/1592)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)

#### Installer

- Drop the cube_ data-label skip from disk auto-detect ([4c770f3](https://github.com/bigstack-oss/cubecos/commit/4c770f3638fa27705aa446498257bf1248ab850a)) by [@traviswu-bigstack](https://github.com/traviswu-bigstack)

#### Instance

- Log when shipping instance metrics to influx fails and when it recovers ([#1605](https://github.com/bigstack-oss/cubecos/pull/1605)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)

#### Ironic

- Drop the dead [inspector] enabled key from ironic.conf ([ef3a5c1](https://github.com/bigstack-oss/cubecos/commit/ef3a5c10c5bcc3abfa1ad444b6a3f95885a0b3a4)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)

#### Jail

- Give the jail a valid machine-id ([#1420](https://github.com/bigstack-oss/cubecos/pull/1420)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)

#### K3s

- Parse every ceph monitor, and stop re-importing present CSI images ([4c6b61e](https://github.com/bigstack-oss/cubecos/commit/4c6b61e8668076c350a0e7c84bd8ca1ebd49bc9f)) by [@traviswu-bigstack](https://github.com/traviswu-bigstack)
- Bundle the ceph-csi registrar tag the charts actually request ([#1385](https://github.com/bigstack-oss/cubecos/pull/1385)) by [@traviswu-bigstack](https://github.com/traviswu-bigstack)
- Resolve the ceph-csi tag check's inputs from the source tree ([#1389](https://github.com/bigstack-oss/cubecos/pull/1389)) by [@SekiXu](https://github.com/SekiXu)
- Bundle the ingress-nginx controller image for air-gapped installs ([b1e149b](https://github.com/bigstack-oss/cubecos/commit/b1e149b7548799deeb02601719edfe88064c495d)) by [@traviswu-bigstack](https://github.com/traviswu-bigstack)
- Bind the engine socket at /run, which crun can resolve ([#1408](https://github.com/bigstack-oss/cubecos/pull/1408)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)
- Let the cache probe's output obey VERBOSE ([e127d51](https://github.com/bigstack-oss/cubecos/commit/e127d513835070ce22766c11bbe5101e95132314)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)
- Keep the cache probe's errors visible when the build is quiet ([a9600ff](https://github.com/bigstack-oss/cubecos/commit/a9600ff705c9eb789909d4195742312338d89685)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)

#### Kafka

- Verify the kafka tarball before unpacking it into the image ([b546f56](https://github.com/bigstack-oss/cubecos/commit/b546f56855bca79dac1d4653aef019e53d89a238)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)
- Replicate topics across the control nodes, capped at three ([39a17a6](https://github.com/bigstack-oss/cubecos/commit/39a17a6674bd851f32e328e3b774f6609239be5f), [refs #672](https://github.com/bigstack-oss/cubecos/issues/672)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)

#### Kapacitor

- Stop listing moderators as InfluxDB peers ([f3f62b1](https://github.com/bigstack-oss/cubecos/commit/f3f62b1f31678004d4ae885530f0b4f478782f99), [refs #1758](https://github.com/bigstack-oss/cubecos/issues/1758)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)
- Reconcile peers and tasks at node_start ([#1791](https://github.com/bigstack-oss/cubecos/pull/1791), [refs #1758](https://github.com/bigstack-oss/cubecos/issues/1758)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)

#### Keycloak

- Create the database with SQL, not the archived terraform mysql provider ([9374f0d](https://github.com/bigstack-oss/cubecos/commit/9374f0d62f47a993149b2e8c3354c803fb6f0357)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)
- Re-assert transaction-xa-enabled so the server stops undoing it ([8713367](https://github.com/bigstack-oss/cubecos/commit/8713367cb56dc230e313895b2c2e9f0f401e76db)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)

#### Keystone

- Pin setuptools in the caracal venv so pkg_resources survives ([91a4f31](https://github.com/bigstack-oss/cubecos/commit/91a4f31a9e8994377c984027608a064697e18860)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)
- Drop the service role create caracal bootstraps itself ([#1304](https://github.com/bigstack-oss/cubecos/pull/1304)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)
- Reload httpd after installing the mellon config ([#1358](https://github.com/bigstack-oss/cubecos/pull/1358), [closes #1357](https://github.com/bigstack-oss/cubecos/issues/1357)) by [@traviswu-bigstack](https://github.com/traviswu-bigstack)
- Repair the whole implied role chain, not just member->reader ([#1383](https://github.com/bigstack-oss/cubecos/pull/1383)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)
- Grant role:service to every service user ([#1362](https://github.com/bigstack-oss/cubecos/pull/1362)) by [@traviswu-bigstack](https://github.com/traviswu-bigstack)
- Allow application credentials to be redeemed ([#1471](https://github.com/bigstack-oss/cubecos/pull/1471)) by [@traviswu-bigstack](https://github.com/traviswu-bigstack)
- Build the implied role chain on upgraded clusters too ([#1588](https://github.com/bigstack-oss/cubecos/pull/1588)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)

#### License

- Import a license whose name has a space or extra dots ([#1352](https://github.com/bigstack-oss/cubecos/pull/1352)) by [@traviswu-bigstack](https://github.com/traviswu-bigstack)

#### Log

- Make the journal persistent so boot failures leave evidence ([0710d29](https://github.com/bigstack-oss/cubecos/commit/0710d29279ecfc7b54279f09b708d447dc9b84a4)) by [@traviswu-bigstack](https://github.com/traviswu-bigstack)

#### Logstash

- Restore the pre-ECS field names the log transformer reads ([1ea3751](https://github.com/bigstack-oss/cubecos/commit/1ea375108c3d212f97cdfd9c929a60606e51b205)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)
- Match the httpd branch with a regexp, not string equality ([21fc25b](https://github.com/bigstack-oss/cubecos/commit/21fc25b8738d18b2d0dbeaab9864fb9abb1e976b)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)
- Never index into a literal %{program}, never store an empty document ([a56f9a2](https://github.com/bigstack-oss/cubecos/commit/a56f9a24b292c2d4ebac89e5827fd443d77cb7fe)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)
- Never name an index after an unresolved field reference ([5a47a16](https://github.com/bigstack-oss/cubecos/commit/5a47a167140840955db6bcdb12c55c1d03d0b254)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)
- Stop logging one INFO line per retried document ([e1e739c](https://github.com/bigstack-oss/cubecos/commit/e1e739c500269ec550b07ac071b49686af3a7910), [refs #672](https://github.com/bigstack-oss/cubecos/issues/672), [refs #1433](https://github.com/bigstack-oss/cubecos/issues/1433)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)

#### Manila

- Make the image-elements pin bump actually take effect ([94a2f7e](https://github.com/bigstack-oss/cubecos/commit/94a2f7ef4b4d0ca0e46a00002e13a3a3778b0507)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)

#### Masakari

- Name libvirt-python in the antelope venv ([dfce87c](https://github.com/bigstack-oss/cubecos/commit/dfce87c8fb5cca3eaf8eb65f40feceb1f6514e40), [closes #1348](https://github.com/bigstack-oss/cubecos/issues/1348)) by [@traviswu-bigstack](https://github.com/traviswu-bigstack)
- Stop recording a failed db sync as migrated ([471f7df](https://github.com/bigstack-oss/cubecos/commit/471f7df032fc5ab2716915fefe3ac1e38edefc59)) by [@SekiXu](https://github.com/SekiXu)
- Stamp the legacy schema on the 3.1.10 -> 3.1.20 roll ([#1576](https://github.com/bigstack-oss/cubecos/pull/1576)) by [@SekiXu](https://github.com/SekiXu)

#### Mirror

- Catch a mirror hidden in a git url section, not just on a key ([d87dd5d](https://github.com/bigstack-oss/cubecos/commit/d87dd5d6843666cd924ac2fa138acba1966cbba7)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)

#### Monasca

- Repoint the per-VM stats consumers and drop the last log branch ([f558eef](https://github.com/bigstack-oss/cubecos/commit/f558eef0aa84a15fb6ee73ad77e6ec40a64bfcca)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)

#### Mysql

- Do not bootstrap galera over a live primary ([bc5681e](https://github.com/bigstack-oss/cubecos/commit/bc5681e2dbe2cd179c462234de0c561033447a17)) by [@traviswu-bigstack](https://github.com/traviswu-bigstack)
- Drop MariaDB's own logrotate file so logrotate stops failing ([9d2ae08](https://github.com/bigstack-oss/cubecos/commit/9d2ae08540687ccc07048850a706d1d548b1a742)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)
- Keep the redo log when forcing a joiner's state transfer ([#1620](https://github.com/bigstack-oss/cubecos/pull/1620)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)

#### Mysql,octavia

- Fail the mysql commit until mysql answers, and stop octavia re-registering on upgrade ([a328873](https://github.com/bigstack-oss/cubecos/commit/a3288733eb30a3d9920d86f3ec0b1360f780219d)) by [@traviswu-bigstack](https://github.com/traviswu-bigstack)

#### Network

- Decide the bond watchdog on reachability, not LACP state ([941d5fa](https://github.com/bigstack-oss/cubecos/commit/941d5fa808e70f54ba0d10cd30d75af6e0e1a3fb)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)
- Only arm the bond watchdog on a signal that has ever worked ([5b8fbe6](https://github.com/bigstack-oss/cubecos/commit/5b8fbe6fd9db1076e77913a329ab347fc7926085), [refs #672](https://github.com/bigstack-oss/cubecos/issues/672)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)
- Repair only the bond the reachability signal speaks about ([33b8ead](https://github.com/bigstack-oss/cubecos/commit/33b8ead1da498ac0e3ace94b5f7329ca200c935f), [refs #672](https://github.com/bigstack-oss/cubecos/issues/672)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)

#### Neutron

- Escalate privsep through the caracal venv helper ([e208bd9](https://github.com/bigstack-oss/cubecos/commit/e208bd9a1d23c94ee77b1726acd9dfb51b0fbba6)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)
- Detect and repair port status stuck DOWN against OVN ([39c4c2b](https://github.com/bigstack-oss/cubecos/commit/39c4c2b591881220846e86718f25c1e0afd7a833)) by [@traviswu-bigstack](https://github.com/traviswu-bigstack)
- Make the ERR_CODE 7 port-status repair actually escalate ([#1289](https://github.com/bigstack-oss/cubecos/pull/1289), [closes #1343](https://github.com/bigstack-oss/cubecos/issues/1343)) by [@traviswu-bigstack](https://github.com/traviswu-bigstack)
- Keep the subnet API alive across the Antelope -> Caracal window ([6b1b2a2](https://github.com/bigstack-oss/cubecos/commit/6b1b2a2df78f15aca114b7b422e5de35158e016d)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)
- Run the OVN northbound sync after pacemaker promotes ovndb ([ee0543c](https://github.com/bigstack-oss/cubecos/commit/ee0543c6dbe69096591f5cd03fa61ca97cb59b39)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)
- Migrate /etc/ovn instead of the stale /var/lib/ovn ([d793341](https://github.com/bigstack-oss/cubecos/commit/d79334152934eae54759a1381269c055684fd375)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)
- Re-add subnets.in_use as a plain column, not a generated one ([#1431](https://github.com/bigstack-oss/cubecos/pull/1431)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)

#### Nova

- Escalate privsep through the caracal venv helper ([c8c4778](https://github.com/bigstack-oss/cubecos/commit/c8c47780cfa6e4c2d7a02c830dd37e3f7edac4d1)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)
- Drop AvailabilityZoneFilter, removed in nova 29.0.0 ([8ffd032](https://github.com/bigstack-oss/cubecos/commit/8ffd03216ae8b6e46c6465135c719010891c97d4)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)
- Put the five stray config options where they are read ([c8c2cc8](https://github.com/bigstack-oss/cubecos/commit/c8c2cc8f8ecfde861f0ead872cc159bc70922bc2)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)
- Scale cpu topology sockets to the live-resize vcpu ceiling ([846cb12](https://github.com/bigstack-oss/cubecos/commit/846cb1288961fd1bc1980cec7157452f1155c1db)) by [@traviswu-bigstack](https://github.com/traviswu-bigstack)
- Reap stale live_resizing task state on compute init ([9c86d1f](https://github.com/bigstack-oss/cubecos/commit/9c86d1f29e0c1b9226cc14d8e6b38173cb5b1d3c)) by [@traviswu-bigstack](https://github.com/traviswu-bigstack)
- Grow vCPUs on the source before an auto-migrate live resize ([#1265](https://github.com/bigstack-oss/cubecos/pull/1265)) by [@traviswu-bigstack](https://github.com/traviswu-bigstack)
- Carry compute_id across the root-slot switch on upgrade ([7562b0c](https://github.com/bigstack-oss/cubecos/commit/7562b0ca1261c6f2a6e9ddaa059dc13cf9cda801)) by [@traviswu-bigstack](https://github.com/traviswu-bigstack)
- Keep root_gb unconstrained for boot-from-volume, and find the disk ([3dd531e](https://github.com/bigstack-oss/cubecos/commit/3dd531efdfbe9b1f9c157e5b8ec6d140e94689fa)) by [@traviswu-bigstack](https://github.com/traviswu-bigstack)

#### Nvidia

- Install the open kernel module so Blackwell GPUs initialize ([#1718](https://github.com/bigstack-oss/cubecos/pull/1718)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)

#### Octavia

- Point amphora heartbeats at every controller, not just one ([e2cfce6](https://github.com/bigstack-oss/cubecos/commit/e2cfce694f5befcd76760eeec693eb7a8c35697b)) by [@traviswu-bigstack](https://github.com/traviswu-bigstack)
- Keep masakari from evacuating amphorae ([0da1235](https://github.com/bigstack-oss/cubecos/commit/0da1235369f68a8b2b2cad922b6a874ef0c662af)) by [@traviswu-bigstack](https://github.com/traviswu-bigstack)
- Land the CA on peers where octavia.conf expects it ([7522f48](https://github.com/bigstack-oss/cubecos/commit/7522f48a23bfc76bfe12945a43fdcea6de4ff43a)) by [@traviswu-bigstack](https://github.com/traviswu-bigstack)
- Stop non-master commits wiping the lb-mgmt ids ([0e14c63](https://github.com/bigstack-oss/cubecos/commit/0e14c630355f425a33256772e722d9cd810cf737)) by [@traviswu-bigstack](https://github.com/traviswu-bigstack)
- Share one zookeeper client across jobboard flows ([#1373](https://github.com/bigstack-oss/cubecos/pull/1373)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)
- Bring octavia_persistence's schema up in migrate_octavia_db ([2f99003](https://github.com/bigstack-oss/cubecos/commit/2f99003306c9487aa622a0375d1035fc2e9d067c)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)
- Mark migrate_octavia_db done only after it succeeds ([#1721](https://github.com/bigstack-oss/cubecos/pull/1721)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)
- Grant octavia_persistence without resetting octavia's password ([#1733](https://github.com/bigstack-oss/cubecos/pull/1733)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)

#### Opensearch

- Drop the jspdf patch that never reached the browser ([c190b94](https://github.com/bigstack-oss/cubecos/commit/c190b9402445811491a897bb8bf98e10997ac25d)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)
- Verify the rpms with the current release key, drop the dead 2.x repo ([4d36c8a](https://github.com/bigstack-oss/cubecos/commit/4d36c8af37cac6c94dbc909170587dd6ff238c00)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)

#### Openstack

- Generate the openstack cli's bash completion at build time ([d3c249f](https://github.com/bigstack-oss/cubecos/commit/d3c249f332c4fdcd657f205f2160c921c0bbdcac)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)
- Restore the nova, cinder, glance, heat and manila cli completions ([#1624](https://github.com/bigstack-oss/cubecos/pull/1624)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)

#### Pacemaker

- Mask openvswitch and thanos-compact on the bootstrap path only ([#1439](https://github.com/bigstack-oss/cubecos/pull/1439), [refs #1439](https://github.com/bigstack-oss/cubecos/issues/1439)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)

#### Placement

- Raise the uwsgi request buffer for caracal's traits query ([54a7cc8](https://github.com/bigstack-oss/cubecos/commit/54a7cc812faca61b928fc38debacdf3e8a2b8a38)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)

#### Prometheus

- Point the self-scrape at the route-prefixed metrics path ([6b5c1af](https://github.com/bigstack-oss/cubecos/commit/6b5c1af165b11acaa21048401815a3cf2b6dc1de), [refs #672](https://github.com/bigstack-oss/cubecos/issues/672)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)
- Write the thanos config files with an explicit mode ([#1430](https://github.com/bigstack-oss/cubecos/pull/1430)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)
- Write the exporter targets cron with an explicit mode ([#1441](https://github.com/bigstack-oss/cubecos/pull/1441)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)
- Bound thanos_objstore_setup with timeout(1) ([53e6aa2](https://github.com/bigstack-oss/cubecos/commit/53e6aa2b19b3de2d6bbc5ab0226d3eaf9336aed6)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)
- Carry objstore.yml across the A/B partition switch ([c5312ab](https://github.com/bigstack-oss/cubecos/commit/c5312ab643bc09b535e1e251660d906d89994000)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)
- Write objstore.yml from node_start, not from a boot commit ([#1601](https://github.com/bigstack-oss/cubecos/pull/1601)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)

#### Rabbitmq

- Enable the feature flags a non-HA node never reached ([#1337](https://github.com/bigstack-oss/cubecos/pull/1337)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)
- Cap the broker start timeout so a wedged start can't stall bootstrap ([#1409](https://github.com/bigstack-oss/cubecos/pull/1409)) by [@traviswu-bigstack](https://github.com/traviswu-bigstack)

#### Roll

- Print the CLI verb, not the internal roll kind ([#1342](https://github.com/bigstack-oss/cubecos/pull/1342), [closes #1334](https://github.com/bigstack-oss/cubecos/issues/1334)) by [@traviswu-bigstack](https://github.com/traviswu-bigstack)

#### Rolling

- Hand off ceph-mgr and verify dashboard before rebooting its node ([5b5d03d](https://github.com/bigstack-oss/cubecos/commit/5b5d03df7d90e58c41e25c82c58bbf352d9fd300)) by [@traviswu-bigstack](https://github.com/traviswu-bigstack)
- Gate each drain on the rejoined node's APIs actually serving ([41841ff](https://github.com/bigstack-oss/cubecos/commit/41841ff439012677f452817107b76365a7f83415)) by [@traviswu-bigstack](https://github.com/traviswu-bigstack)
- Scope the API-ready gate to control nodes ([#1400](https://github.com/bigstack-oss/cubecos/pull/1400), [refs #1391](https://github.com/bigstack-oss/cubecos/issues/1391)) by [@traviswu-bigstack](https://github.com/traviswu-bigstack)
- Roll edge-core and moderator in the control tier of an upgrade ([841f904](https://github.com/bigstack-oss/cubecos/commit/841f904aae7690e74e3ce06085d656778568148f)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)

#### Sdk

- Reach neutron through the openstack cli, not the removed neutron one ([da7c067](https://github.com/bigstack-oss/cubecos/commit/da7c0676a19a7569406f1b2b2c23daad2ce6daa1)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)
- Fall back to cubesys.controller.ip in shared_id before the hostname ([83af3f9](https://github.com/bigstack-oss/cubecos/commit/83af3f9a4d9418a50cc4238c226e0c71d414ec2a)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)

#### Ssh

- Scope ControlMaster to root so service users can ssh ([#1368](https://github.com/bigstack-oss/cubecos/pull/1368)) by [@traviswu-bigstack](https://github.com/traviswu-bigstack)

#### Telegraf

- Strip ImportCredential from the packaged unit ([05fd705](https://github.com/bigstack-oss/cubecos/commit/05fd705522726d9c6f3e82ae8895be08479e8d50)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)

#### Terraform

- Log the diagnostics terraform reported when a module fails ([c2e6ce2](https://github.com/bigstack-oss/cubecos/commit/c2e6ce2bbede2c2618ee6c3fc4147eb481b5c6f2)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)
- Rebuild the tf tree when its sources change ([5f05f31](https://github.com/bigstack-oss/cubecos/commit/5f05f31700cce9fd5e532d08b15bf87725eed812)) by [@traviswu-bigstack](https://github.com/traviswu-bigstack)

#### Thanos

- Skip RGW when objstore.yml is already current ([795e767](https://github.com/bigstack-oss/cubecos/commit/795e7678bec6f7bab1d5ef3332a6810eb5bcc6a3)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)

### <!-- 3 -->:boom: Refactor

#### Build

- Promote caracal to the openstack release ([#1467](https://github.com/bigstack-oss/cubecos/pull/1467), [closes #625](https://github.com/bigstack-oss/cubecos/issues/625)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)

#### Cinder

- Install the configs the wheels carry ([e5528ec](https://github.com/bigstack-oss/cubecos/commit/e5528ecfb44f8a942f343c599ce2a6394f1e118c)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)

#### Elk

- Give each service its own rootfs_install target ([8fd8bbe](https://github.com/bigstack-oss/cubecos/commit/8fd8bbef472dc1ec2f261fdd490e2fcc7b4922f9)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)
- Move the beats units out of the logstash directory ([c3bd324](https://github.com/bigstack-oss/cubecos/commit/c3bd32415d04169b63e76c68d2e7fe33c86ac4da)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)
- Install upstream's beats units instead of vendored copies ([d970a9f](https://github.com/bigstack-oss/cubecos/commit/d970a9f1505c25cdb1b50be10ade4f24772c511b)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)

#### Glance

- Install the configs and metadefs the wheels carry ([#1310](https://github.com/bigstack-oss/cubecos/pull/1310)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)

#### Gpu

- Retire the generation-1 GPU CLI surface ([0bebc03](https://github.com/bigstack-oss/cubecos/commit/0bebc03e66cefdf60b7ae0b8c397df0db2bd6b49), [refs #827](https://github.com/bigstack-oss/cubecos/issues/827)) by [@SekiXu](https://github.com/SekiXu)
- Derive a device profile name through one shared function ([2acd296](https://github.com/bigstack-oss/cubecos/commit/2acd2966c841bf1d26c1db91f81cbb4360802048), [refs #818](https://github.com/bigstack-oss/cubecos/issues/818)) by [@SekiXu](https://github.com/SekiXu)

#### Httpd

- Drop the dead Require ip allowance from server-status ([bb48613](https://github.com/bigstack-oss/cubecos/commit/bb486135b1c818905f3f87de035789b77e18feb6)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)

#### Influxdb

- Stop pointing ceph-mgr at influxdb ([e990979](https://github.com/bigstack-oss/cubecos/commit/e990979c5b3ec38011400b80ea18d630375c76ad)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)
- Drop the dead ceph database plumbing ([b092842](https://github.com/bigstack-oss/cubecos/commit/b09284236babdb580092c78fede57f040ba25bd8)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)

#### Keystone

- Retire senlin the way monasca is retired ([8b57176](https://github.com/bigstack-oss/cubecos/commit/8b571762dfd14f77509a9557712c6a98f80620be)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)

#### Manila

- Drop the nfs export helper patch, 18.3.0 carries it upstream ([99145dd](https://github.com/bigstack-oss/cubecos/commit/99145dd0662c6456a46ab619a41603e84f135402)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)

#### Neutron

- Drop the two config groups nothing reads ([06e13de](https://github.com/bigstack-oss/cubecos/commit/06e13de3cb3ac073e2f873fe5511ab5946e18894)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)
- Install the configs the neutron wheels carry ([77e1b68](https://github.com/bigstack-oss/cubecos/commit/77e1b68baecac5230ae43a595ce3f2005d141314)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)

#### Nova

- Install the configs the nova wheel carries ([316a24c](https://github.com/bigstack-oss/cubecos/commit/316a24c30f1343e52a086f1e3e333fb491f16c45)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)
- Drop the two configs nothing reads ([e7a51c2](https://github.com/bigstack-oss/cubecos/commit/e7a51c2d7904af54c5280189f31aaacd5ef6bc08)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)
- Carry python patches as reviewable unified diffs ([441a6aa](https://github.com/bigstack-oss/cubecos/commit/441a6aad91398315f140ffa9fd0220d3e3f4edd9)) by [@traviswu-bigstack](https://github.com/traviswu-bigstack)
- Drop the mdev-era vGPU type auto-detection ([d1865c4](https://github.com/bigstack-oss/cubecos/commit/d1865c4568cd37f944274b1f6b2f8ba0b3e3762d), [refs #827](https://github.com/bigstack-oss/cubecos/issues/827)) by [@SekiXu](https://github.com/SekiXu)
- Own the per-instance metrics cron on compute nodes ([8972503](https://github.com/bigstack-oss/cubecos/commit/897250377c31831625dcab852b21bb46824e1674)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)

#### Octavia

- Pin the amphora image build to the release tag and make it re-entrant ([b638f8b](https://github.com/bigstack-oss/cubecos/commit/b638f8bab27b35578ed87f41dc27c967510437ed)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)

#### Opensearch

- Drop the jvm.options writer that never ran ([#1379](https://github.com/bigstack-oss/cubecos/pull/1379)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)

#### Rabbitmq

- Override the broker unit with a drop-in instead of replacing it ([6d57cb3](https://github.com/bigstack-oss/cubecos/commit/6d57cb3282c4429b466a18c10c968ee17a153fce)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)

#### Stats

- Drop the dead ceph storage stats and their kapacitor join ([3dc584a](https://github.com/bigstack-oss/cubecos/commit/3dc584a21b862329d8a78de024d718eaaef314d7)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)

#### Terraform

- Drop the mysql module now that nothing targets it ([#1347](https://github.com/bigstack-oss/cubecos/pull/1347)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)

#### Watcher

- Drop metric_map.yaml with the monasca datasource ([44f0a56](https://github.com/bigstack-oss/cubecos/commit/44f0a567406f8c65757a687be30c9747a1cbbb6e)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)
- Carry the caracal patches as unified diffs ([875881f](https://github.com/bigstack-oss/cubecos/commit/875881f6cad13b1d26a6d5186421526580dc81b9)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)

### <!-- 4 -->:memo: Documentation

#### Cinder

- Correct where cinder actually reaches privsep ([#1313](https://github.com/bigstack-oss/cubecos/pull/1313)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)

#### Haproxy

- Remove no longer true comments ([#1448](https://github.com/bigstack-oss/cubecos/pull/1448)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)

#### Health

- Drop no longer true comments ([#1457](https://github.com/bigstack-oss/cubecos/pull/1457)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)

#### Httpd

- Say who actually reads server-status now ([e7d627e](https://github.com/bigstack-oss/cubecos/commit/e7d627e0670084dbb057408b9144c343444a6835)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)

#### Manila

- Name manila-ui as the second consumer of the antelope client ([#1353](https://github.com/bigstack-oss/cubecos/pull/1353)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)

#### Mysql

- Correct why mysql_upgrade waits for version uniformity ([#1298](https://github.com/bigstack-oss/cubecos/pull/1298)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)

#### Nova

- Correct which services still reach the antelope privsep helper ([#1315](https://github.com/bigstack-oss/cubecos/pull/1315)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)
- Trim inline rationale that belongs in the PR ([#1371](https://github.com/bigstack-oss/cubecos/pull/1371)) by [@traviswu-bigstack](https://github.com/traviswu-bigstack)
- Trim inline rationale that belongs in the PR ([#1429](https://github.com/bigstack-oss/cubecos/pull/1429)) by [@traviswu-bigstack](https://github.com/traviswu-bigstack)

#### Privsep

- Drop manila from the antelope helper's dependents ([8858775](https://github.com/bigstack-oss/cubecos/commit/88587755b3fd07392c29a13dec36e705a45ecea6)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)

#### Stats

- Record why the per-VM series prune is still bounded ([d9d4954](https://github.com/bigstack-oss/cubecos/commit/d9d49543ad088a5184bb5d29d92e7e09b8be7a26)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)

#### Telegraf

- Re-anchor the restart drop-in note on 1.30.3 ([#1378](https://github.com/bigstack-oss/cubecos/pull/1378)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)

### Miscellaneous Tasks

#### Elk

- Drop the unused logstash log4j2.properties ([c511b1f](https://github.com/bigstack-oss/cubecos/commit/c511b1f43b2bd28fd35e55dc6f86a9340bbc6367)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)
- Drop the unused elasticsearch log4j2.properties ([74a9d26](https://github.com/bigstack-oss/cubecos/commit/74a9d267d1de8dbd06dc93c7444c0d3ea0addcde)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)
- Pin the two logstash output plugins ([24e1504](https://github.com/bigstack-oss/cubecos/commit/24e15049e7c67f93ee46c319630ddb4880c04071)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)

#### Grafana

- Stop installing the two unused grafana-cli plugins ([#1428](https://github.com/bigstack-oss/cubecos/pull/1428), [refs #699](https://github.com/bigstack-oss/cubecos/issues/699)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)

#### Hex

- Bump hex link ([#1295](https://github.com/bigstack-oss/cubecos/pull/1295)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)
- Bump submodule to eb1468d — preflight report staging ([a5caa43](https://github.com/bigstack-oss/cubecos/commit/a5caa4317d26694ebfb1dba99a38d5f0c0bee313)) by [@traviswu-bigstack](https://github.com/traviswu-bigstack)
- Bump submodule for the logrotate fixes ([8089d60](https://github.com/bigstack-oss/cubecos/commit/8089d601829ed656099859ae15c4d12fc263adf1)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)
- Bump submodule for the logrotate sharedscripts fix ([f85faa3](https://github.com/bigstack-oss/cubecos/commit/f85faa336134bfe29269d9442828d88e5fb463af)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)
- Bump submodule for the trim/compression ordering fix ([fadbc94](https://github.com/bigstack-oss/cubecos/commit/fadbc949a4dec1c58cfd20b6887313dc74ee1ce5), [refs #1192](https://github.com/bigstack-oss/cubecos/issues/1192)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)
- Bump submodule for the age-bounded log retention ([4e5e9de](https://github.com/bigstack-oss/cubecos/commit/4e5e9de77510305b8e43efd1b087f03effc5ca23), [refs #1192](https://github.com/bigstack-oss/cubecos/issues/1192), [refs #1433](https://github.com/bigstack-oss/cubecos/issues/1433)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)
- Bump submodule for the syslog trim fix ([dba9e8e](https://github.com/bigstack-oss/cubecos/commit/dba9e8e7f15c575b1f5de51cebff4663c0e44483), [refs #1192](https://github.com/bigstack-oss/cubecos/issues/1192), [refs #1433](https://github.com/bigstack-oss/cubecos/issues/1433)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)
- Bump submodule for the daily-schedule retention sizing ([#1433](https://github.com/bigstack-oss/cubecos/pull/1433), [refs #1192](https://github.com/bigstack-oss/cubecos/issues/1192)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)
- Bump hex to bring in bootstrap rebuild fix ([#1515](https://github.com/bigstack-oss/cubecos/pull/1515)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)
- Bump submodule for the root .bash_profile fix ([#1622](https://github.com/bigstack-oss/cubecos/pull/1622), [refs #1609](https://github.com/bigstack-oss/cubecos/issues/1609)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)

#### Kernel

- Bump kernel from 6.12.103 to 6.12.105 ([bae8059](https://github.com/bigstack-oss/cubecos/commit/bae8059ca7e6b0c734ebf5daba0ca8c7a40392c1)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)
- Bump kernel from 6.12.105 to 6.12.107 ([#1416](https://github.com/bigstack-oss/cubecos/pull/1416)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)
- Bump kernel from 6.12.107 to 6.12.110 ([75908e2](https://github.com/bigstack-oss/cubecos/commit/75908e288fb3341c7bb5f30e33e4d62c6b58dad7)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)

#### Miscellaneous

- Correct the comments the removed privsep symlink falsified ([#1394](https://github.com/bigstack-oss/cubecos/pull/1394), [refs #639](https://github.com/bigstack-oss/cubecos/issues/639)) by [@SekiXu](https://github.com/SekiXu)
- Correct the comments the horizon and cli hops falsified ([ef44ced](https://github.com/bigstack-oss/cubecos/commit/ef44cedfb5ddef5d5a0980548ad12b0aded9940b), [refs #636](https://github.com/bigstack-oss/cubecos/issues/636)) by [@SekiXu](https://github.com/SekiXu)

#### Monasca

- Remove the accounts monasca left behind ([e98313b](https://github.com/bigstack-oss/cubecos/commit/e98313be0600e0cff5a04aa191405478ed2bdcff)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)

#### Release

- Pin rc artifacts for v3.1.20 ([#1507](https://github.com/bigstack-oss/cubecos/pull/1507)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)
- Pin the rc branch for v3.1.20 ([698d74b](https://github.com/bigstack-oss/cubecos/commit/698d74b2d00b3f85187c5cf2a6661c6452cc4d3b)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)

#### Telegraf

- Drop the unused rpm build target ([f215d4b](https://github.com/bigstack-oss/cubecos/commit/f215d4b4ed119b806fd87373b3aa188c18314e55)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)

#### Version

- Bump cubecos version to v3.1.20 ([628dad4](https://github.com/bigstack-oss/cubecos/commit/628dad48c715cfd68f69895d8cc9f6d714a980c5)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)

### Security

#### Deps

- Bump step-security/harden-runner from 2.20.1 to 2.21.0 ([#1297](https://github.com/bigstack-oss/cubecos/pull/1297)) by [@dependabot[bot]](https://github.com/dependabot[bot])
- Bump step-security/harden-runner from 2.21.0 to 2.21.1 ([#1414](https://github.com/bigstack-oss/cubecos/pull/1414)) by [@dependabot[bot]](https://github.com/dependabot[bot])

### Build

#### Ceph

- Upgrade ceph from quincy 17.2.6 to reef 18.2.8 ([3688dad](https://github.com/bigstack-oss/cubecos/commit/3688dadc9def902ba4c3f783c4fd3a3667576119)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)
- Keep the ceph venv out of the shipped image ([dce6453](https://github.com/bigstack-oss/cubecos/commit/dce64531cb612ded9ee54099f81a1b3c0fce84c7)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)

#### Deps

- Bump github/codeql-action/upload-sarif ([#1296](https://github.com/bigstack-oss/cubecos/pull/1296)) by [@dependabot[bot]](https://github.com/dependabot[bot])
- Bump github/codeql-action/upload-sarif ([#1364](https://github.com/bigstack-oss/cubecos/pull/1364)) by [@dependabot[bot]](https://github.com/dependabot[bot])
- Bump github/codeql-action/upload-sarif ([#1413](https://github.com/bigstack-oss/cubecos/pull/1413)) by [@dependabot[bot]](https://github.com/dependabot[bot])
- Bump github/codeql-action/upload-sarif ([#1501](https://github.com/bigstack-oss/cubecos/pull/1501)) by [@dependabot[bot]](https://github.com/dependabot[bot])

#### Exporters

- Package the prometheus exporters phase 1 needs ([9007ba9](https://github.com/bigstack-oss/cubecos/commit/9007ba96a6e8d8ee9a467fc5bbe8f6feecbac314)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)
- Ensure /etc/default exists for the exporter units ([e26ce33](https://github.com/bigstack-oss/cubecos/commit/e26ce33c9bcc07b9b9ac2f96b8003a571bc0aa6a)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)

#### Heavyfs

- Stop erasing ceph release rpms, disable the quincy repo instead ([47ca1b3](https://github.com/bigstack-oss/cubecos/commit/47ca1b34b70610b135b61b8189901ba229ebe665)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)
- Rotate logs hourly so the maxsize cap is enforced ([1f7fc7d](https://github.com/bigstack-oss/cubecos/commit/1f7fc7da38f9ac9d9665f1852a6ecdc23b1d060c)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)

#### Hex

- Bump for the pinned sbom tooling ([1954de4](https://github.com/bigstack-oss/cubecos/commit/1954de413b2906ad3974ad64f3f32d2ede1959d4)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)
- Bump for the checkauth/pamauth build-hygiene fix ([30d2b16](https://github.com/bigstack-oss/cubecos/commit/30d2b166db2b3cc24e02a56bbf26faa347c65c78)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)

#### Jail

- Let CI mount a git config into the jail ([0ce7236](https://github.com/bigstack-oss/cubecos/commit/0ce72366680f0a9820e9a1ddda56a12a80d2935b)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)

#### K3s

- Restore the binary from a cache when one has this version ([54be2f7](https://github.com/bigstack-oss/cubecos/commit/54be2f73ae3e2202243b8667793756a89b38ec22)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)

#### Keycloak

- Move to the keycloakx chart line that ships keycloak 22 ([5c8ca50](https://github.com/bigstack-oss/cubecos/commit/5c8ca50657846f952effb8fa091ad2d7a5729d15)) by [@SekiXu](https://github.com/SekiXu)
- Point the bundled image at the 22 login package ([#1410](https://github.com/bigstack-oss/cubecos/pull/1410)) by [@SekiXu](https://github.com/SekiXu)

#### Main

- Fail the build if an internal endpoint would ship ([eb48408](https://github.com/bigstack-oss/cubecos/commit/eb4840871e7071cbaefe2c95439dfa96cdf3b52a)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)

#### Mirror

- Make the GitHub release-asset host overridable ([f3ef336](https://github.com/bigstack-oss/cubecos/commit/f3ef336e7168ad24b6a8aa3ec4398407fcdbbe07)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)
- Give every remaining upstream its own redirect seam ([9fa7065](https://github.com/bigstack-oss/cubecos/commit/9fa7065a3d07ea6d0d7210eb69a4739c2b294c23)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)

#### Neutron

- Pin the OVN 24.03 rpms the caracal hop resolved to ([ee073cf](https://github.com/bigstack-oss/cubecos/commit/ee073cfa81f36dcde90f43546898b690588e1b83)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)

#### Openstack

- Move the caracal venv's setuptools pin to a 2024 release ([497cb81](https://github.com/bigstack-oss/cubecos/commit/497cb81cede82608e43a99e16cad729cc9b7f802)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)

#### Qemu

- Move the version lock to 10.1.0-23.el9 ([#1314](https://github.com/bigstack-oss/cubecos/pull/1314)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)

#### Release

- Unpin the component branches for 3.1.20 development ([50bd357](https://github.com/bigstack-oss/cubecos/commit/50bd357c239708e2b80e658d5ae72edf594e77f8)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)

#### Terraform

- Bump the keycloak provider to the last mrparkers release ([efd9287](https://github.com/bigstack-oss/cubecos/commit/efd92876082bf2fd6cdd9895299198c135530017)) by [@SekiXu](https://github.com/SekiXu)

### Test

#### Cyborg

- Cover the pgpu passthrough filter offline ([#1382](https://github.com/bigstack-oss/cubecos/pull/1382), [refs #633](https://github.com/bigstack-oss/cubecos/issues/633)) by [@SekiXu](https://github.com/SekiXu)

#### Gpu

- Cover the framebuffer-size rule of gpu_resource_set validation ([#1338](https://github.com/bigstack-oss/cubecos/pull/1338), [refs #1316](https://github.com/bigstack-oss/cubecos/issues/1316)) by [@SekiXu](https://github.com/SekiXu)

#### Nova

- Unit tests for the live-resize headroom helpers ([d323ba6](https://github.com/bigstack-oss/cubecos/commit/d323ba6458a739ab59b7d9aa3560bdbe5cee1ed6)) by [@traviswu-bigstack](https://github.com/traviswu-bigstack)

