# Unit tests for the cube change to OVNMechanismDriver._init_hash_ring
# (gazpacho_patch/plugins/ml2/drivers/ovn/mech_driver/mech_driver.py.patch).
#
# A uWSGI worker respawned after a SIGKILL computes the same hash ring node_uuid and
# start time as the worker it replaces. These run the real _init_hash_ring and
# ovn_hash_ring_db against an in-memory SQLite table, so the duplicate row is refused
# by the database as it is in MariaDB.
#
# Kept outside gazpacho_patch/: neutron.mk installs that directory onto every node.
# Run against a node's gazpacho venv (neutron already importable):
#   /opt/openstack-gazpacho/bin/python -m unittest discover -s . -p 'test_*.py' -v

import inspect
import types
import unittest

from neutron_lib import context as n_context
from neutron_lib.db import api as db_api
from oslo_config import cfg

from neutron.common import utils as n_utils
from neutron.conf import common as common_config
from neutron.db.models import ovn as ovn_models
from neutron.db import ovn_hash_ring_db
from neutron.plugins.ml2.drivers.ovn.mech_driver import mech_driver

GROUP = 'mechanism_driver'
HOST = 'cc1'
START = 1797698436          # a uWSGI master's start-time (%t)
# created_at as the table returns it: UTC without tzinfo
CREATED = n_utils.ts_to_datetime(START).replace(tzinfo=None)

# Without the retry and transaction decorators, so a refused insert surfaces at once
# instead of after the retry limit
init_hash_ring = inspect.unwrap(mech_driver.OVNMechanismDriver._init_hash_ring)


def setUpModule():
    common_config.register_core_common_config_opts(cfg.CONF)
    cfg.CONF([], project='neutron', default_config_files=[])
    cfg.CONF.set_override('host', HOST)
    db_api.get_context_manager().configure(connection='sqlite://')
    engine = db_api.get_context_manager().writer.get_engine()
    ovn_models.OVNHashRing.__table__.create(engine)


class TestInitHashRing(unittest.TestCase):

    def setUp(self):
        self.ctx = n_context.get_admin_context()
        with db_api.CONTEXT_WRITER.using(self.ctx):
            self.ctx.session.query(ovn_models.OVNHashRing).delete()

    def _worker(self, worker_id, start=START):
        node = ovn_hash_ring_db.get_node_uuid(GROUP, HOST, worker_id)
        return types.SimpleNamespace(hash_ring_group=GROUP, node_uuid=node,
                                     start_time=start)

    def _init(self, worker):
        with db_api.CONTEXT_WRITER.using(self.ctx):
            init_hash_ring(worker, self.ctx)

    def _rows(self):
        with db_api.CONTEXT_READER.using(self.ctx):
            return {(r.node_uuid, r.created_at) for r in
                    self.ctx.session.query(ovn_models.OVNHashRing)}

    def test_respawned_worker_registers(self):
        # Worker 1 starts, is killed with SIGKILL (no handler removes its row) and is
        # respawned by the same master: same node_uuid, same start time
        self._init(self._worker(1))
        self._init(self._worker(1))
        self.assertEqual({(self._worker(1).node_uuid, CREATED)}, self._rows())

    def test_sibling_worker_row_kept(self):
        w1, w2 = self._worker(1), self._worker(2)
        self._init(w1)
        self._init(w2)
        self._init(w1)          # w1 respawned
        self.assertEqual({w1.node_uuid, w2.node_uuid},
                         {n for n, _ in self._rows()})

    def test_rows_of_previous_start_removed(self):
        old = START - 600
        self._init(self._worker(1, start=old))
        self._init(self._worker(2, start=old))
        self._init(self._worker(1))     # the unit restarted: new start time
        self.assertEqual({(self._worker(1).node_uuid, CREATED)}, self._rows())


if __name__ == '__main__':
    unittest.main()
