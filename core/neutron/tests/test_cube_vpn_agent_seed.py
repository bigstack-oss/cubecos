# Unit tests for the cube change to neutron-vpnaas OVNVPNAgentMonitor.watch_agent_events
# (gazpacho_vpnaas_patch/services/vpn/ovn/agent_monitor.py.patch).
#
# watch_agent_events runs once the southbound IDL has loaded, so a VPN agent already in
# Chassis_Private never fires the create event. The patch adds those rows to the agent
# cache at that point; without it get_vpn_services_on_host finds no VPN agent on the host.
#
# Kept outside gazpacho_vpnaas_patch/: neutron.mk installs that directory onto every node.
# Run against a node's gazpacho venv:
#   /opt/openstack-gazpacho/bin/python -m unittest discover -s . -p 'test_*.py' -v

import types
import unittest
from unittest import mock

from neutron.plugins.ml2.drivers.ovn.agent import neutron_agent
from neutron.plugins.ml2.drivers.ovn.mech_driver.ovsdb import ovsdb_monitor

from neutron_vpnaas.services.vpn.common import constants
from neutron_vpnaas.services.vpn.ovn import agent_monitor


def _chassis_private(external_ids, hostname='cc1'):
    chassis = types.SimpleNamespace(hostname=hostname, name='ch-' + hostname,
                                    other_config={}, external_ids={})
    return types.SimpleNamespace(external_ids=external_ids, chassis=[chassis],
                                 nb_cfg_timestamp=1797698436000, nb_cfg=1)


class TestWatchAgentEvents(unittest.TestCase):

    def setUp(self):
        self.cache = neutron_agent.AgentCache(driver=mock.Mock())
        self.cache.agents.clear()
        self.addCleanup(self.cache.agents.clear)

    def _watch(self, rows):
        idl = ovsdb_monitor.OvnSbIdl.__new__(ovsdb_monitor.OvnSbIdl)
        idl.driver = mock.Mock()
        idl.notify_handler = mock.Mock()
        idl.tables = {'Chassis_Private': types.SimpleNamespace(
            rows={i: r for i, r in enumerate(rows)})}
        l3 = types.SimpleNamespace(_sb_ovn=types.SimpleNamespace(
            ovsdb_connection=types.SimpleNamespace(idl=idl)))
        with mock.patch.object(agent_monitor.directory, 'get_plugin',
                               return_value=l3):
            agent_monitor.OVNVPNAgentMonitor().watch_agent_events()
        return idl

    def test_loaded_vpn_agent_is_cached(self):
        vpn = _chassis_private({constants.OVN_AGENT_VPN_ID_KEY: 'vpn-1',
                                constants.OVN_AGENT_VPN_SB_CFG_KEY: '3'})
        idl = self._watch([vpn])
        agent = self.cache.get('vpn-1')
        self.assertEqual(constants.AGENT_TYPE_VPN, agent.agent_type)
        self.assertEqual('cc1', agent.chassis.hostname)
        # The event for later changes is still registered
        idl.notify_handler.watch_event.assert_called_once()
        self.assertIsInstance(idl.notify_handler.watch_event.call_args[0][0],
                              agent_monitor.ChassisVPNAgentWriteEvent)

    def test_only_vpn_agents_are_added(self):
        metadata_only = _chassis_private({'neutron:ovn-metadata-id': 'md-1'},
                                         hostname='cc2')
        self._watch([metadata_only])
        self.assertEqual([], list(self.cache))


if __name__ == '__main__':
    unittest.main()
