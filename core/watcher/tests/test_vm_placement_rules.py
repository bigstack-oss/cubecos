# Unit tests for the cube vm_placement_rules strategy.
#
# Outside core/watcher/gazpacho_patch/ because watcher.mk installs everything in
# the patch dir verbatim onto the rootfs.
#
# Runs standalone (watcher is stubbed when not importable):
#   python3.11 -m unittest discover -s core/watcher/tests -v

import datetime
import importlib.util
import os
import sys
import types
import unittest

SRC = os.path.join(os.path.dirname(os.path.abspath(__file__)), os.pardir,
                   'gazpacho_patch', 'watcher', 'decision_engine', 'strategy',
                   'strategies', 'vm_placement_rules.py')


def _stub_watcher():
    """Minimal stand-ins for the watcher modules the strategy imports."""
    def mod(name, **attrs):
        m = sys.modules.get(name) or types.ModuleType(name)
        m.__dict__.update(attrs)
        sys.modules[name] = m
        return m

    class _Log(object):
        def __getattr__(self, name):
            return lambda *a, **k: None

    class UnclassifiedStrategy(object):
        def __init__(self, config, osc=None):
            self.input_parameters = {}

        # as watcher 14.1.2 strategies/base.py BaseStrategy.execute
        def execute(self, audit=None):
            self.pre_execute()
            self.do_execute(audit=audit)
            self.post_execute()
            self.solution.compute_global_efficacy()
            return self.solution

    mod('oslo_log', log=mod('oslo_log.log', getLogger=lambda n: _Log()))
    mod('watcher')
    mod('watcher._i18n', _=lambda s: s)
    mod('watcher.decision_engine')
    mod('watcher.decision_engine.model')
    mod('watcher.decision_engine.model.element',
        InstanceState=types.SimpleNamespace(
            ACTIVE=types.SimpleNamespace(value='active')))
    mod('watcher.decision_engine.strategy')
    mod('watcher.decision_engine.strategy.strategies', base=mod(
        'watcher.decision_engine.strategy.strategies.base',
        UnclassifiedStrategy=UnclassifiedStrategy))


try:
    from watcher.decision_engine.strategy.strategies import base as _base
    # another test module's stub may be loaded already, without this class
    if not hasattr(_base, 'UnclassifiedStrategy'):
        raise ImportError
except ImportError:
    _stub_watcher()

_spec = importlib.util.spec_from_file_location('vm_placement_rules', SRC)
vpr = importlib.util.module_from_spec(_spec)
_spec.loader.exec_module(vpr)


class FakeInstance(object):
    def __init__(self, uuid, state='active', exclude=False, vcpus=1,
                 memory=1024):
        self.uuid = uuid
        self.name = uuid
        self.vcpus = vcpus
        self.memory = memory
        self.state = state
        self.watcher_exclude = exclude


class FakeNode(object):
    def __init__(self, name, instances=(), vcpus=16, memory=16384,
                 status='enabled'):
        self.uuid = name
        self.hostname = name
        self.vcpus = vcpus
        self.memory = memory
        self.status = status
        self.state = 'up'
        self.instances = list(instances)


class FakeModel(object):
    def __init__(self, *nodes):
        self.nodes = nodes

    def get_all_compute_nodes(self):
        return dict((n.uuid, n) for n in self.nodes)

    def get_instance_by_uuid(self, uuid):
        for n in self.nodes:
            for i in n.instances:
                if i.uuid == uuid:
                    return i
        raise LookupError(uuid)

    def get_node_by_instance_uuid(self, uuid):
        for n in self.nodes:
            if any(i.uuid == uuid for i in n.instances):
                return n
        raise LookupError(uuid)

    def get_node_free_resources(self, node):
        return {'vcpu': node.vcpus - sum(i.vcpus for i in node.instances),
                'memory': node.memory - sum(i.memory for i in node.instances)}

    def migrate_instance(self, inst, src, dest):
        src.instances.remove(inst)
        dest.instances.append(inst)
        return True

    def host_of(self, uuid):
        return self.get_node_by_instance_uuid(uuid).hostname


NOW = datetime.datetime(2026, 12, 11, 12, 0, 0)


def ago(minutes):
    return NOW - datetime.timedelta(minutes=minutes)


class Strategy(vpr.VMPlacementRules):
    def __init__(self, model, rules, held=(), moves=None):
        # skip the base __init__: it wants config and clients
        self.compute_model = model
        self.input_parameters = {'rules': rules}
        self.rule_status = {}
        self.held = set(held)
        # {uuid: (status, when)} of each instance's latest migration
        self.last_moves = dict(moves or {})
        self.actions = []

    @staticmethod
    def _now():
        return NOW

    def _held_instances(self, audit):
        return self.held

    def _last_move(self, uuid):
        return self.last_moves.get(uuid)

    def add_action_migrate(self, instance, migration_type, src, dest):
        self.actions.append((instance.uuid, src.hostname, dest.hostname))


def vm(uuid, **kw):
    return FakeInstance(uuid, **kw)


def rule(name, rtype, instances, hosts=None, **kw):
    r = dict(name=name, type=rtype, instances=list(instances), **kw)
    if hosts is not None:
        r['hosts'] = list(hosts)
    return r


def run(model, rules, **kw):
    s = Strategy(model, rules, **kw)
    s.do_execute()
    return s


class TestAffinity(unittest.TestCase):
    def test_vms_on_two_hosts_end_up_together(self):
        m = FakeModel(FakeNode('h1', [vm('a')]), FakeNode('h2', [vm('b')]),
                      FakeNode('h3'))
        s = run(m, [rule('r', 'affinity', 'ab')])
        self.assertEqual(1, len(s.actions))
        self.assertEqual(m.host_of('a'), m.host_of('b'))
        self.assertEqual(vpr.PLANNED, s.rule_status['r'][0])

    def test_already_together_is_met_without_moves(self):
        m = FakeModel(FakeNode('h1', [vm('a'), vm('b')]), FakeNode('h2'))
        s = run(m, [rule('r', 'affinity', 'ab')])
        self.assertEqual([], s.actions)
        self.assertEqual(vpr.MET, s.rule_status['r'][0])

    def test_others_follow_the_vm_an_operator_moved(self):
        # b was just live-migrated to h2 by hand: a follows it, b stays
        m = FakeModel(FakeNode('h1', [vm('a'), vm('c')]),
                      FakeNode('h2', [vm('b')]))
        s = run(m, [rule('r', 'affinity', 'abc')],
                moves={'b': ('completed', ago(1))})
        self.assertEqual({('a', 'h1', 'h2'), ('c', 'h1', 'h2')},
                         set(s.actions))

    def test_most_recent_move_is_the_anchor(self):
        m = FakeModel(FakeNode('h1', [vm('a')]), FakeNode('h2', [vm('b')]))
        s = run(m, [rule('r', 'affinity', 'ab')],
                moves={'a': ('completed', ago(5)),
                       'b': ('completed', ago(2))})
        self.assertEqual([('a', 'h1', 'h2')], s.actions)

    def test_a_member_still_moving_holds_the_rule(self):
        # the model may show b on h2 before nova records the move as done
        m = FakeModel(FakeNode('h1', [vm('a')]), FakeNode('h2', [vm('b')]))
        s = run(m, [rule('r', 'affinity', 'ab')],
                moves={'b': ('running', ago(0))})
        self.assertEqual([], s.actions)
        self.assertEqual(vpr.UNMET, s.rule_status['r'][0])

    def test_an_old_or_failed_move_is_not_the_anchor(self):
        for last in (('completed', ago(31)), ('error', ago(1))):
            m = FakeModel(FakeNode('h1', [vm('a'), vm('c')]),
                          FakeNode('h2', [vm('b')]))
            s = run(m, [rule('r', 'affinity', 'abc')], moves={'b': last})
            # no anchor: the host with most members wins
            self.assertEqual([('b', 'h2', 'h1')], s.actions, last)

    def test_without_room_on_the_anchor_nothing_moves(self):
        m = FakeModel(FakeNode('h1', [vm('a', memory=8192)]),
                      FakeNode('h2', [vm('b')], memory=4096))
        s = run(m, [rule('r', 'affinity', 'ab')],
                moves={'b': ('completed', ago(1))})
        self.assertEqual([], s.actions)
        self.assertEqual(vpr.UNMET, s.rule_status['r'][0])

    def test_host_that_cannot_hold_them_is_skipped(self):
        # h1 holds most members but has no room for the last one
        m = FakeModel(FakeNode('h1', [vm('a'), vm('b')], memory=2048),
                      FakeNode('h2', [vm('c')]))
        s = run(m, [rule('r', 'affinity', 'abc')])
        self.assertEqual({('a', 'h1', 'h2'), ('b', 'h1', 'h2')},
                         set(s.actions))

    def test_a_vm_that_cannot_move_decides_the_host(self):
        m = FakeModel(FakeNode('h1', [vm('a'), vm('c')]),
                      FakeNode('h2', [vm('b', state='stopped')]))
        s = run(m, [rule('r', 'affinity', 'abc')])
        self.assertEqual({('a', 'h1', 'h2'), ('c', 'h1', 'h2')},
                         set(s.actions))

    def test_held_vms_on_two_hosts_leave_the_rule_unmet(self):
        m = FakeModel(FakeNode('h1', [vm('a')]), FakeNode('h2', [vm('b')]))
        s = run(m, [rule('r', 'affinity', 'ab')], held={'a', 'b'})
        self.assertEqual([], s.actions)
        self.assertEqual(vpr.UNMET, s.rule_status['r'][0])


class TestAntiAffinity(unittest.TestCase):
    def test_vms_on_one_host_are_spread(self):
        m = FakeModel(FakeNode('h1', [vm('a'), vm('b'), vm('c')]),
                      FakeNode('h2'), FakeNode('h3'))
        s = run(m, [rule('r', 'anti-affinity', 'abc')])
        self.assertEqual(2, len(s.actions))
        self.assertEqual(3, len(set(m.host_of(u) for u in 'abc')))

    def test_more_vms_than_hosts_spreads_as_far_as_possible(self):
        m = FakeModel(FakeNode('h1', [vm('a'), vm('b'), vm('c'), vm('d')]),
                      FakeNode('h2'), FakeNode('h3'))
        s = run(m, [rule('r', 'anti-affinity', 'abcd')])
        self.assertEqual(2, len(s.actions))
        self.assertEqual(3, len(set(m.host_of(u) for u in 'abcd')))
        self.assertEqual(vpr.UNMET, s.rule_status['r'][0])

    def test_a_partial_spread_is_stable_on_the_next_run(self):
        m = FakeModel(FakeNode('h1', [vm('a'), vm('b'), vm('c')]),
                      FakeNode('h2'))
        run(m, [rule('r', 'anti-affinity', 'abc')])
        s = run(m, [rule('r', 'anti-affinity', 'abc')])
        self.assertEqual([], s.actions)
        self.assertEqual(vpr.UNMET, s.rule_status['r'][0])

    def test_vms_that_cannot_move_stay_and_the_rest_spread(self):
        m = FakeModel(FakeNode('h1', [vm('a', state='stopped'),
                                      vm('b', state='stopped'), vm('c')]),
                      FakeNode('h2'))
        s = run(m, [rule('r', 'anti-affinity', 'abc')])
        self.assertEqual([('c', 'h1', 'h2')], s.actions)

    def test_the_vm_an_operator_moved_keeps_its_host(self):
        # a was moved onto b's host: b makes way
        m = FakeModel(FakeNode('h1', [vm('a'), vm('b')]), FakeNode('h2'))
        s = run(m, [rule('r', 'anti-affinity', 'ab')],
                moves={'a': ('completed', ago(1))})
        self.assertEqual([('b', 'h1', 'h2')], s.actions)

    def test_disabled_host_is_not_a_destination(self):
        m = FakeModel(FakeNode('h1', [vm('a'), vm('b')]),
                      FakeNode('h2', status='disabled'), FakeNode('h3'))
        s = run(m, [rule('r', 'anti-affinity', 'ab')])
        self.assertEqual('h3', s.actions[0][2])


class TestHostRules(unittest.TestCase):
    def test_vm_outside_the_hosts_moves_in(self):
        m = FakeModel(FakeNode('h1', [vm('a')]), FakeNode('h2'),
                      FakeNode('h3'))
        s = run(m, [rule('r', 'host-affinity', 'a', hosts=['h2', 'h3'])])
        self.assertEqual(1, len(s.actions))
        self.assertIn(m.host_of('a'), ('h2', 'h3'))

    def test_vm_on_an_avoided_host_moves_off(self):
        m = FakeModel(FakeNode('h1', [vm('a'), vm('b')]), FakeNode('h2'))
        s = run(m, [rule('r', 'host-anti-affinity', 'ab', hosts=['h1'])])
        self.assertEqual('h2', m.host_of('a'))
        self.assertEqual('h2', m.host_of('b'))

    def test_no_room_in_the_hosts_moves_nothing(self):
        m = FakeModel(FakeNode('h1', [vm('a', memory=8192)]),
                      FakeNode('h2', memory=4096))
        s = run(m, [rule('r', 'host-affinity', 'a', hosts=['h2'])])
        self.assertEqual([], s.actions)
        self.assertEqual(vpr.UNMET, s.rule_status['r'][0])

    def test_unknown_hosts_make_the_rule_invalid(self):
        m = FakeModel(FakeNode('h1', [vm('a')]))
        s = run(m, [rule('r', 'host-affinity', 'a', hosts=['nope'])])
        self.assertEqual(vpr.INVALID, s.rule_status['r'][0])


class TestRuleSet(unittest.TestCase):
    def test_changing_a_rule_applies_to_running_vms(self):
        m = FakeModel(FakeNode('h1', [vm('a')]), FakeNode('h2', [vm('b')]))
        run(m, [rule('r', 'affinity', 'ab')])
        self.assertEqual(m.host_of('a'), m.host_of('b'))
        run(m, [rule('r', 'anti-affinity', 'ab')])
        self.assertNotEqual(m.host_of('a'), m.host_of('b'))

    def test_a_bad_rule_is_skipped_and_the_rest_still_run(self):
        m = FakeModel(FakeNode('h1', [vm('a')]), FakeNode('h2', [vm('b')]))
        s = run(m, [rule('bad', 'sideways', 'ab'), 'junk',
                    rule('nohosts', 'host-affinity', 'a'),
                    rule('r', 'affinity', 'ab')])
        self.assertEqual(vpr.INVALID, s.rule_status['bad'][0])
        self.assertEqual(vpr.INVALID, s.rule_status['#1'][0])
        self.assertEqual(vpr.INVALID, s.rule_status['nohosts'][0])
        self.assertEqual(vpr.PLANNED, s.rule_status['r'][0])

    def test_rules_that_are_not_a_list_do_not_raise(self):
        m = FakeModel(FakeNode('h1', [vm('a')]))
        s = run(m, {'r': 'affinity'})
        self.assertEqual([], s.actions)
        self.assertEqual(vpr.INVALID, s.rule_status['rules'][0])

    def test_disabled_rule_moves_nothing(self):
        m = FakeModel(FakeNode('h1', [vm('a')]), FakeNode('h2', [vm('b')]))
        s = run(m, [rule('r', 'affinity', 'ab', enabled=False)])
        self.assertEqual([], s.actions)
        self.assertEqual(vpr.DISABLED, s.rule_status['r'][0])

    def test_deleted_vms_are_ignored(self):
        m = FakeModel(FakeNode('h1', [vm('a')]), FakeNode('h2', [vm('b')]))
        s = run(m, [rule('r', 'affinity', ['a', 'b', 'gone'])])
        self.assertEqual(1, len(s.actions))

    def test_a_move_that_breaks_another_rule_is_not_made(self):
        # keep: a and b together on h1. apart: c (just moved to h1) and a.
        # Moving a away would break "keep", so "apart" stays unmet.
        m = FakeModel(FakeNode('h1', [vm('a'), vm('b'), vm('c')]),
                      FakeNode('h2'))
        s = run(m, [rule('keep', 'affinity', 'ab'),
                    rule('apart', 'anti-affinity', 'ac')],
                moves={'c': ('completed', ago(1))})
        self.assertEqual([], s.actions)
        self.assertEqual(vpr.MET, s.rule_status['keep'][0])
        self.assertEqual(vpr.UNMET, s.rule_status['apart'][0])
        self.assertIn('keep', s.rule_status['apart'][1])

    def test_no_compute_model_skips_the_run_without_raising(self):
        # a stale model raises ClusterStateStale from compute_model
        s = Strategy(FakeModel(), [rule('r', 'affinity', 'ab')])
        s.solution = types.SimpleNamespace(
            compute_global_efficacy=lambda: None)

        def stale():
            raise RuntimeError('ClusterStateStale')
        s.pre_execute = stale
        self.assertIs(s.solution, s.execute())
        self.assertEqual([], s.actions)

    def test_a_planning_error_plans_nothing_and_does_not_raise(self):
        m = FakeModel(FakeNode('h1', [vm('a')]), FakeNode('h2', [vm('b')]))
        s = Strategy(m, [rule('r', 'affinity', 'ab')])

        def boom(audit):
            raise RuntimeError('nova down')
        s._held_instances = boom
        s.do_execute()
        self.assertEqual([], s.actions)


class FakeCompute(object):
    """openstacksdk's compute proxy: generators of resources."""

    def __init__(self, groups=(), migrations=()):
        self._groups = list(groups)
        self._migrations = list(migrations)

    def server_groups(self, *, all_projects=False, **query):
        return iter(self._groups)

    def migrations(self, server_id=None, **query):
        return (m for m in self._migrations if m.server_id == server_id)


class TestNovaLookups(unittest.TestCase):
    """The real lookups, against a fake openstacksdk compute proxy."""

    def strategy(self, compute):
        s = vpr.VMPlacementRules.__new__(vpr.VMPlacementRules)
        s._sdk_compute = compute
        s._moves = {}
        return s

    def test_hard_group_members_are_held(self):
        g = types.SimpleNamespace
        s = self.strategy(FakeCompute(groups=[
            g(policies=['affinity'], policy=None, member_ids=['a', 'b']),
            g(policies=['soft-anti-affinity'], policy=None,
              member_ids=['c']),
            g(policies=None, policy='anti-affinity', member_ids=['d'])]))
        self.assertEqual({'a', 'b', 'd'}, s._held_instances(None))

    def test_latest_migration_wins(self):
        m = types.SimpleNamespace
        s = self.strategy(FakeCompute(migrations=[
            m(server_id='a', status='completed',
              created_at='2026-12-10T21:21:44.000000',
              updated_at='2026-12-10T21:22:27.000000'),
            m(server_id='a', status='running',
              created_at='2026-12-10T21:23:21.000000', updated_at=None),
            m(server_id='b', status='completed',
              created_at='2026-12-10T21:00:00.000000',
              updated_at='2026-12-10T21:00:30.000000')]))
        self.assertEqual(
            ('running', datetime.datetime(2026, 12, 10, 21, 23, 21)),
            s._last_move('a'))
        self.assertIsNone(s._last_move('nope'))


class FakeWatcherObjects(unittest.TestCase):
    """Swap in fake watcher.objects / watcher.common.context modules."""

    def install(self, **classes):
        objects = types.ModuleType('watcher.objects')
        objects.__dict__.update(classes)
        objects.action = types.SimpleNamespace(
            State=types.SimpleNamespace(FAILED='FAILED'))
        context = types.ModuleType('watcher.common.context')
        context.make_context = lambda **kw: 'ctx'
        common = types.ModuleType('watcher.common')
        common.context = context
        watcher = sys.modules.get('watcher') or types.ModuleType('watcher')
        saved = dict((k, sys.modules.get(k)) for k in (
            'watcher', 'watcher.objects', 'watcher.common',
            'watcher.common.context'))
        saved_attr = getattr(watcher, 'objects', None)
        watcher.objects = objects
        sys.modules.update({
            'watcher': watcher, 'watcher.objects': objects,
            'watcher.common': common, 'watcher.common.context': context})

        def restore():
            for k, v in saved.items():
                if v is None:
                    sys.modules.pop(k, None)
                else:
                    sys.modules[k] = v
            sys.modules['watcher'].objects = saved_attr
        self.addCleanup(restore)


class TestPrunePlans(FakeWatcherObjects):
    """_prune_plans against fake watcher objects."""

    def setUp(self):
        self.log = []
        self.listed = {}
        log, listed = self.log, self.listed

        class Thing(object):
            def __init__(self, kind, uuid):
                self.kind, self.uuid = kind, uuid

            def destroy(self):
                log.append((self.kind, self.uuid))

        plans = {'p1': ['x1', 'x2'], 'p2': []}

        class ActionPlan(object):
            @staticmethod
            def list(ctx, limit=None, filters=None):
                listed.update(filters, limit=limit)
                return [Thing('plan', u) for u in plans]

        class Action(object):
            @staticmethod
            def list(ctx, filters=None):
                return [Thing('action', u)
                        for u in plans[filters['action_plan_uuid']]]

        self.install(ActionPlan=ActionPlan, Action=Action)

    def test_old_finished_plans_of_this_audit_go_actions_first(self):
        s = Strategy(FakeModel(), [])
        self.assertEqual(2, s._prune_plans(types.SimpleNamespace(uuid='au')))
        self.assertEqual({
            'audit_uuid': 'au',
            'state__in': ('SUCCEEDED', 'FAILED', 'CANCELLED', 'SUPERSEDED'),
            'created_at__lt': datetime.datetime(2026, 12, 10, 12, 0, 0),
            'limit': 500}, self.listed)
        self.assertEqual([('action', 'x1'), ('action', 'x2'), ('plan', 'p1'),
                          ('plan', 'p2')], self.log)

    def test_without_an_audit_nothing_is_pruned(self):
        s = Strategy(FakeModel(), [])
        self.assertEqual(0, s._prune_plans(None))
        self.assertEqual({}, self.listed)

    def test_a_pruning_error_does_not_stop_planning(self):
        m = FakeModel(FakeNode('h1', [vm('a')]), FakeNode('h2', [vm('b')]))
        s = Strategy(m, [rule('r', 'affinity', 'ab')])

        def boom(audit):
            raise RuntimeError('db down')
        s._prune_plans = boom
        s.do_execute()
        self.assertEqual(1, len(s.actions))


class TestAuditLookups(FakeWatcherObjects):
    """_load_rules and the failed-move half of _held_instances."""

    def test_rules_are_read_from_the_stored_audit(self):
        stored = [rule('r', 'anti-affinity', 'ab')]

        class Audit(object):
            @staticmethod
            def get_by_uuid(ctx, uuid):
                return types.SimpleNamespace(parameters={'rules': stored})
        self.install(Audit=Audit)
        s = Strategy(FakeModel(), [rule('r', 'affinity', 'ab')])
        self.assertEqual(stored, s._load_rules(types.SimpleNamespace(uuid='u')))

    def test_rules_fall_back_to_the_scheduled_parameters(self):
        class Audit(object):
            @staticmethod
            def get_by_uuid(ctx, uuid):
                raise RuntimeError('db down')
        self.install(Audit=Audit)
        scheduled = [rule('r', 'affinity', 'ab')]
        s = Strategy(FakeModel(), scheduled)
        self.assertEqual(scheduled,
                         s._load_rules(types.SimpleNamespace(uuid='u')))

    def test_vms_whose_move_failed_recently_are_held(self):
        seen = {}

        def action(vm_uuid, updated, created=None):
            return types.SimpleNamespace(
                input_parameters={'resource_id': vm_uuid},
                updated_at=updated, created_at=created)

        class Action(object):
            @staticmethod
            def list(ctx, filters=None, **kw):
                seen.update(filters)
                return [action('recent', ago(10)), action('old', ago(31)),
                        action('created-only', None, ago(5))]
        self.install(Action=Action)
        s = vpr.VMPlacementRules.__new__(vpr.VMPlacementRules)
        s._sdk_compute = FakeCompute()
        s._now = lambda: NOW
        self.assertEqual({'recent', 'created-only'},
                         s._held_instances(types.SimpleNamespace(uuid='au')))
        self.assertEqual({'audit_uuid': 'au', 'state': 'FAILED'}, seen)


if __name__ == '__main__':
    unittest.main()
