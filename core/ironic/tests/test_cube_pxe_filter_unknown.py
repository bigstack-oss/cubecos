# Unit tests for the cube change to ironic's PXEFilterManager._sync
# (<release>_patch/pxe_filter/service.py.patch).
#
# Upstream writes the "allow" wildcard record for unknown MACs whenever a node is under
# inspection. The patch keeps it at "ignore" unless [auto_discovery] enabled is set, so
# the deploy server's dnsmasq never answers a VM on the flat network.
#
# Kept outside <release>_patch/, which holds only *.patch and *.orig. Run against a
# node's venv, where ironic is importable:
#   /opt/openstack-gazpacho/bin/python -m unittest discover -s . -p 'test_*.py' -v

import os
import shutil
import tempfile
import types
import unittest
from unittest import mock

from ironic.common import states
from ironic.conf import CONF
from ironic.pxe_filter import service

ALLOW = '*:*:*:*:*:*\n'
DENY = '*:*:*:*:*:*,ignore\n'


class TestSyncUnknownHosts(unittest.TestCase):

    def setUp(self):
        self.hostsdir = tempfile.mkdtemp()
        self.addCleanup(shutil.rmtree, self.hostsdir)
        CONF.set_override('dhcp_hostsdir', self.hostsdir, group='pxe_filter')
        self.addCleanup(CONF.clear_override, 'dhcp_hostsdir', group='pxe_filter')

    def _sync(self, inspecting):
        ports = [types.SimpleNamespace(address='52:54:00:00:00:01', node_id=1),
                 types.SimpleNamespace(address='52:54:00:00:00:02', node_id=2)]
        db = mock.Mock()
        db.get_nodeinfo_list.return_value = [(n, 'agent') for n in inspecting]
        db.get_port_list.return_value = ports
        service.PXEFilterManager('cc1')._sync(db)
        db.get_nodeinfo_list.assert_called_once_with(
            columns=['id', 'inspect_interface'],
            filters={'provision_state_in': [states.INSPECTWAIT,
                                            states.INSPECTING]})

    def _read(self, name):
        with open(os.path.join(self.hostsdir, name)) as f:
            return f.read()

    def test_unknown_ignored_while_inspecting(self):
        self._sync(inspecting=[1])
        self.assertEqual(DENY, self._read('unknown_hosts_filter'))
        # the node under inspection is still answered, the other one is not
        self.assertEqual('52:54:00:00:00:01\n', self._read('52:54:00:00:00:01'))
        self.assertEqual('52:54:00:00:00:02,ignore\n',
                         self._read('52:54:00:00:00:02'))

    def test_unknown_ignored_without_inspection(self):
        self._sync(inspecting=[])
        self.assertEqual(DENY, self._read('unknown_hosts_filter'))
        self.assertEqual('52:54:00:00:00:01,ignore\n',
                         self._read('52:54:00:00:00:01'))

    def test_removed_mac_ignored_while_inspecting(self):
        # a record left by a port ironic no longer has stays at ignore too
        with open(os.path.join(self.hostsdir, '52:54:00:00:00:09'), 'w') as f:
            f.write('52:54:00:00:00:09\n')
        self._sync(inspecting=[1])
        self.assertEqual('52:54:00:00:00:09,ignore\n',
                         self._read('52:54:00:00:00:09'))

    def test_auto_discovery_allows_unknown(self):
        CONF.set_override('enabled', True, group='auto_discovery')
        self.addCleanup(CONF.clear_override, 'enabled', group='auto_discovery')
        self._sync(inspecting=[])
        self.assertEqual(ALLOW, self._read('unknown_hosts_filter'))


if __name__ == '__main__':
    unittest.main()
