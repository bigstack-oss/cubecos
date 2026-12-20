# Unit tests for the cube neutron and neutron-vpnaas patches

These live here rather than in `core/neutron/<release>_patch/` or
`<release>_vpnaas_patch/` on purpose: `neutron.mk`'s `rootfs_install` installs everything
in those directories that is not `*.patch` / `*.orig` onto the rootfs.

## Running them

Against a node's gazpacho venv, where neutron and neutron-vpnaas are importable:

```bash
scp test_cube_*.py root@<node>:/tmp/
ssh root@<node> 'cd /tmp && /opt/openstack-gazpacho/bin/python -m unittest test_cube_hash_ring_respawn test_cube_vpn_agent_seed -v'
```

Only `unittest` and `unittest.mock` are used: the venv has no pytest, and neutron's own
test base classes need oslotest, testtools and testresources, which it does not have
either. The hash ring tests use an in-memory SQLite table instead.
