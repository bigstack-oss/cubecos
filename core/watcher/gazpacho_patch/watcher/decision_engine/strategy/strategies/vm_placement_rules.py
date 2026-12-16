# CubeCOS: admin-defined VM placement rules that can be changed after they are
# created and apply to running VMs. The rules live in this audit's parameters;
# each run checks all of them together and plans the live migrations that
# make them hold. Anti-affinity spreads as far as it can; the other rules move
# only when they can be met as a whole.

import collections
import datetime

from oslo_log import log

from watcher._i18n import _
from watcher.decision_engine.model import element
from watcher.decision_engine.strategy.strategies import base

LOG = log.getLogger(__name__)

AFFINITY = 'affinity'
ANTI_AFFINITY = 'anti-affinity'
HOST_AFFINITY = 'host-affinity'
HOST_ANTI_AFFINITY = 'host-anti-affinity'
RULE_TYPES = (AFFINITY, ANTI_AFFINITY, HOST_AFFINITY, HOST_ANTI_AFFINITY)
HOST_TYPES = (HOST_AFFINITY, HOST_ANTI_AFFINITY)

# nova enforces these on live migration and wins over the rules here
HARD_POLICIES = frozenset(('affinity', 'anti-affinity'))
# a member moved this recently is the one the others adjust to; a move of
# ours that failed this recently is not planned again
RECENT = datetime.timedelta(minutes=30)
MOVE_DONE = ('completed', 'finished', 'confirmed', 'done')
MOVE_STOPPED = ('error', 'failed', 'cancelled', 'reverted')
# every run leaves an action plan, empty or not: keep a day of them
KEEP_PLANS = datetime.timedelta(days=1)
PLAN_DONE = ('SUCCEEDED', 'FAILED', 'CANCELLED', 'SUPERSEDED')
PRUNE_BATCH = 500

MET = 'met'
PLANNED = 'planned'
UNMET = 'unmet'
INVALID = 'invalid'
DISABLED = 'disabled'


class Rule(object):
    def __init__(self, name, type, instances, hosts=(), enabled=True):
        self.name = name
        self.type = type
        self.instances = list(instances)
        self.hosts = list(hosts)
        self.enabled = enabled


def parse_rules(raw):
    """The usable rules, and (name, reason) for each one skipped.

    A bad rule must not raise: watcher marks a CONTINUOUS audit FAILED on any
    exception and stops scheduling it, which would stop every other rule too.
    The audit PATCH API does not validate parameters against get_schema.
    """
    rules, invalid, seen = [], [], set()
    if not isinstance(raw, list):
        return rules, [('rules', 'not a list')]
    for i, r in enumerate(raw):
        if not isinstance(r, dict):
            invalid.append(('#%d' % i, 'not an object'))
            continue
        name = r.get('name')
        if not isinstance(name, str) or not name:
            invalid.append(('#%d' % i, 'no name'))
            continue
        if name in seen:
            invalid.append((name, 'duplicate name'))
            continue
        seen.add(name)
        rtype = r.get('type')
        if rtype not in RULE_TYPES:
            invalid.append((name, 'unknown type %r' % (rtype,)))
            continue
        insts = r.get('instances', [])
        if (not isinstance(insts, list) or
                not all(isinstance(u, str) for u in insts)):
            invalid.append((name, 'instances is not a list of uuids'))
            continue
        hosts = r.get('hosts', [])
        if (not isinstance(hosts, list) or
                not all(isinstance(h, str) for h in hosts)):
            invalid.append((name, 'hosts is not a list of host names'))
            continue
        if rtype in HOST_TYPES and not hosts:
            invalid.append((name, '%s needs hosts' % rtype))
            continue
        enabled = r.get('enabled', True)
        if not isinstance(enabled, bool):
            invalid.append((name, 'enabled is not a boolean'))
            continue
        # dict.fromkeys: drop repeats, keep order
        rules.append(Rule(name, rtype, dict.fromkeys(insts),
                          dict.fromkeys(hosts), enabled))
    return rules, invalid


class VMPlacementRules(base.UnclassifiedStrategy):
    """Keep VMs together, apart, on or off given hosts, as rules say."""

    def __init__(self, config, osc=None):
        super(VMPlacementRules, self).__init__(config, osc)
        self.rule_status = {}

    @classmethod
    def get_name(cls):
        return "vm_placement_rules"

    @classmethod
    def get_display_name(cls):
        return _("VM Placement Rules Strategy")

    @classmethod
    def get_translatable_display_name(cls):
        return "VM Placement Rules Strategy"

    @classmethod
    def get_schema(cls):
        # items stay loose: parse_rules checks each rule so that one bad rule
        # is skipped instead of failing the audit
        return {
            "properties": {
                "rules": {
                    "description": "placement rules, checked together",
                    "type": "array",
                    "items": {"type": "object"},
                    "default": [],
                },
            },
        }

    # -- inputs from outside the compute model ---------------------------

    def _load_rules(self, audit):
        """This audit's rules as stored now.

        A CONTINUOUS audit's job keeps the audit object it was scheduled with
        and passes its parameters to the strategy; an edit reaches that object
        only when the previous run saves it. Reading the row makes an edit
        count from the next run.
        """
        if audit is not None:
            try:
                from watcher.common import context
                from watcher import objects
                fresh = objects.Audit.get_by_uuid(
                    context.make_context(is_admin=True), audit.uuid)
                return (fresh.parameters or {}).get('rules', [])
            except Exception:
                LOG.warning("vm_placement_rules: cannot reread audit %s, "
                            "using the parameters it was scheduled with",
                            audit.uuid)
        return self.input_parameters.get('rules', [])

    def _compute(self):
        """The openstacksdk compute proxy, made once per strategy.

        watcher 16 dropped novaclient and with it OpenStackClients.nova();
        NovaHelper holds the sdk connection upstream's strategies use.
        """
        if getattr(self, '_sdk_compute', None) is None:
            from watcher.common import nova_helper
            self._sdk_compute = nova_helper.NovaHelper(
                osc=self.osc).connection.compute
        return self._sdk_compute

    @staticmethod
    def _now():
        # naive UTC, as nova and watcher timestamps are
        return datetime.datetime.now(
            datetime.timezone.utc).replace(tzinfo=None)

    def _held_instances(self, audit):
        """Uuids this run must not move.

        Members of a hard nova server group, and instances whose move this
        audit planned failed recently (nova would most likely refuse again).
        """
        held = set()
        for group in self._compute().server_groups(all_projects=True):
            # 'policies' up to microversion 2.63, 'policy' from 2.64
            policies = set(getattr(group, 'policies', None) or
                           [getattr(group, 'policy', None)])
            if policies & HARD_POLICIES:
                held.update(group.member_ids)
        if audit is not None:
            from watcher.common import context
            from watcher import objects
            since = self._now() - RECENT
            for action in objects.Action.list(
                    context.make_context(is_admin=True),
                    filters={'audit_uuid': audit.uuid,
                             'state': objects.action.State.FAILED}):
                when = action.updated_at or action.created_at
                if when is not None and when.replace(tzinfo=None) >= since:
                    held.add((action.input_parameters or {}).get(
                        'resource_id'))
        return held

    def _prune_plans(self, audit):
        """Delete this audit's finished action plans older than KEEP_PLANS.

        A CONTINUOUS audit leaves one plan per run (1440 a day at 60 s), and
        nothing in watcher removes a finished plan of a live audit:
        action_plan_expiry only cancels RECOMMENDED ones and purge only takes
        soft-deleted rows. Doing it here runs it once per run, on the node
        that runs the audit. Actions first: ActionPlan.destroy() only takes
        the efficacy indicators along.
        """
        if audit is None:
            return 0
        from watcher.common import context
        from watcher import objects
        ctx = context.make_context(is_admin=True)
        plans = objects.ActionPlan.list(
            ctx, limit=PRUNE_BATCH,
            filters={'audit_uuid': audit.uuid, 'state__in': PLAN_DONE,
                     'created_at__lt': self._now() - KEEP_PLANS})
        for plan in plans:
            for action in objects.Action.list(
                    ctx, filters={'action_plan_uuid': plan.uuid}):
                action.destroy()
            plan.destroy()
        return len(plans)

    def _last_move(self, uuid):
        """(status, when) of the instance's latest migration, or None."""
        if uuid not in self._moves:
            moves = list(self._compute().migrations(server_id=uuid))
            last = max(moves, key=lambda m: m.created_at, default=None)
            self._moves[uuid] = None if last is None else (
                last.status, datetime.datetime.strptime(
                    (last.updated_at or last.created_at)[:19],
                    '%Y-%m-%dT%H:%M:%S'))
        return self._moves[uuid]

    # -- evaluation -------------------------------------------------------

    def _members(self, rule):
        """The rule's instances that exist, with the node each runs on."""
        members = []
        for uuid in rule.instances:
            try:
                inst = self.compute_model.get_instance_by_uuid(uuid)
                node = self.compute_model.get_node_by_instance_uuid(uuid)
            except Exception:
                # deleted since the rule was written
                continue
            members.append((inst, node))
        return members

    def _satisfied(self, rule):
        hosts = [n.hostname for _i, n in self._members(rule)]
        if rule.type == AFFINITY:
            return len(set(hosts)) <= 1
        if rule.type == ANTI_AFFINITY:
            return len(set(hosts)) == len(hosts)
        if rule.type == HOST_AFFINITY:
            return all(h in rule.hosts for h in hosts)
        return not any(h in rule.hosts for h in hosts)

    def _movable(self, inst):
        return (inst.state == element.InstanceState.ACTIVE.value and
                not inst.watcher_exclude and
                inst.uuid not in self._held)

    @staticmethod
    def _usable(node):
        return (getattr(node, 'state', 'up') == 'up' and
                getattr(node, 'status', 'enabled') == 'enabled')

    def _anchor(self, members):
        """The member whose move completed most recently, within RECENT."""
        since = self._now() - RECENT
        moved = []
        for inst, _node in members:
            last = self._last_move(inst.uuid)
            if last and last[0] in MOVE_DONE and last[1] >= since:
                moved.append((last[1], inst.uuid))
        return max(moved)[1] if moved else None

    def _moving(self, members):
        """Whether a member's migration is still under way.

        The compute model may already show it on the new host; planning now
        would move it straight back before the move that put it there is
        recorded as done.
        """
        for inst, _node in members:
            last = self._last_move(inst.uuid)
            if last and last[0] not in MOVE_DONE + MOVE_STOPPED:
                return True
        return False

    # -- planning: each returns [(inst, src, dest)] or None if not possible

    def _fits(self, free, node, inst):
        f = free.setdefault(
            node.uuid, dict(self.compute_model.get_node_free_resources(node)))
        return f['vcpu'] >= inst.vcpus and f['memory'] >= inst.memory

    @staticmethod
    def _take(free, node, inst):
        free[node.uuid]['vcpu'] -= inst.vcpus
        free[node.uuid]['memory'] -= inst.memory

    def _roomiest(self, nodes, free, inst):
        """The usable node with the most free memory that fits inst."""
        fit = [n for n in nodes if self._usable(n) and self._fits(free, n, inst)]
        if not fit:
            return None
        return max(fit, key=lambda n: (free[n.uuid]['memory'], n.hostname))

    def _solve_affinity(self, members, nodes):
        fixed = set(n.uuid for i, n in members if not self._movable(i))
        on = dict((n.uuid, n) for _i, n in members)
        if len(fixed) > 1:
            return None
        anchor = self._anchor(members)
        if fixed:
            candidates = [on[fixed.pop()]]
        elif anchor is not None:
            # the others follow the VM an operator moved
            candidates = [n for i, n in members if i.uuid == anchor]
        else:
            # where most members already are, then the roomiest
            count = collections.Counter(n.uuid for _i, n in members)
            mem = dict((n.uuid, self.compute_model.get_node_free_resources(
                n)['memory']) for n in nodes)
            candidates = sorted(
                (n for n in nodes if self._usable(n)),
                key=lambda n: (-count[n.uuid], -mem[n.uuid], n.hostname))
        for dest in candidates:
            free, moves = {}, []
            for inst, src in members:
                if src.uuid == dest.uuid:
                    continue
                if not self._fits(free, dest, inst):
                    break
                self._take(free, dest, inst)
                moves.append((inst, src, dest))
            else:
                if moves and not self._usable(dest):
                    continue
                return moves
        return None

    def _solve_anti_affinity(self, members, nodes):
        """Spread as far as possible: a VM with no free host to go to stays."""
        anchor = self._anchor(members)
        by_node = collections.defaultdict(list)
        for inst, node in members:
            by_node[node.uuid].append((inst, node))
        taken = set(by_node)
        free, moves = {}, []
        for _uuid, here in sorted(by_node.items()):
            if len(here) < 2:
                continue
            # VMs that cannot move stay; if all can, keep the one an operator
            # moved here (the others stay off its host), else the first
            stays = set(p[0].uuid for p in here if not self._movable(p[0]))
            if not stays:
                stays.add(anchor if anchor in set(p[0].uuid for p in here)
                          else min(p[0].uuid for p in here))
            for inst, src in here:
                if inst.uuid in stays:
                    continue
                dest = self._roomiest(
                    [n for n in nodes if n.uuid not in taken], free, inst)
                if dest is None:
                    continue
                self._take(free, dest, inst)
                taken.add(dest.uuid)
                moves.append((inst, src, dest))
        return moves

    def _solve_hosts(self, rule, members, nodes):
        inside = rule.type == HOST_AFFINITY
        wanted = [n for n in nodes if (n.hostname in rule.hosts) == inside]
        free, moves = {}, []
        for inst, src in members:
            if (src.hostname in rule.hosts) == inside:
                continue
            if not self._movable(inst):
                return None
            dest = self._roomiest(wanted, free, inst)
            if dest is None:
                return None
            self._take(free, dest, inst)
            moves.append((inst, src, dest))
        return moves

    def _solve(self, rule, members, nodes):
        if rule.type == AFFINITY:
            return self._solve_affinity(members, nodes)
        if rule.type == ANTI_AFFINITY:
            return self._solve_anti_affinity(members, nodes)
        return self._solve_hosts(rule, members, nodes)

    def _apply(self, moves):
        done = []
        for inst, src, dest in moves:
            if not self.compute_model.migrate_instance(inst, src, dest):
                self._revert(done)
                return False
            done.append((inst, src, dest))
        return True

    def _revert(self, moves):
        for inst, src, dest in reversed(moves):
            self.compute_model.migrate_instance(inst, dest, src)

    def _plan(self, rules):
        nodes = sorted(self.compute_model.get_all_compute_nodes().values(),
                       key=lambda n: n.hostname)
        planned = []
        for rule in sorted(rules, key=lambda r: r.name):
            if not rule.enabled:
                self.rule_status[rule.name] = (DISABLED, '')
                continue
            if rule.type in HOST_TYPES and not any(
                    n.hostname in rule.hosts for n in nodes):
                self.rule_status[rule.name] = (INVALID, 'no such hosts')
                continue
            if self._satisfied(rule):
                self.rule_status[rule.name] = (MET, '')
                continue
            members = self._members(rule)
            if self._moving(members):
                self.rule_status[rule.name] = (UNMET, 'a member is moving')
                continue
            moves = self._solve(rule, members, nodes)
            if not moves:
                self.rule_status[rule.name] = (UNMET, 'cannot be met')
                continue
            # a move must not break another rule that holds now
            holding = [r for r in rules if r is not rule and r.enabled and
                       self._satisfied(r)]
            if not self._apply(moves):
                self.rule_status[rule.name] = (UNMET, 'cannot be met')
                continue
            broken = [r.name for r in holding if not self._satisfied(r)]
            if broken:
                self._revert(moves)
                self.rule_status[rule.name] = (
                    UNMET, 'conflicts with %s' % ', '.join(sorted(broken)))
                continue
            planned.extend(moves)
            if self._satisfied(rule):
                self.rule_status[rule.name] = (
                    PLANNED, '%d move(s)' % len(moves))
            else:
                self.rule_status[rule.name] = (
                    UNMET, 'spread as far as possible, %d move(s)' % len(moves))
        return planned

    # -- strategy hooks ---------------------------------------------------

    def execute(self, audit=None):
        # base.execute() without its exceptions: watcher marks a CONTINUOUS
        # audit FAILED on any of them and never runs it again. The compute
        # model raises while it is stale (a sync failed, e.g. nova was down)
        # or not built yet; that run plans nothing and the next one retries.
        try:
            self.pre_execute()
        except Exception:
            LOG.warning("vm_placement_rules: no usable compute model, "
                        "skipping this run", exc_info=True)
            return self.solution
        self.do_execute(audit=audit)
        try:
            self.post_execute()
        except Exception:
            LOG.exception("vm_placement_rules: post_execute failed")
        self.solution.compute_global_efficacy()
        return self.solution

    def pre_execute(self):
        self._pre_execute()

    def do_execute(self, audit=None):
        self.rule_status = {}
        try:
            pruned = self._prune_plans(audit)
            if pruned:
                LOG.info("vm_placement_rules: deleted %d old action plan(s)",
                         pruned)
        except Exception:
            LOG.exception("vm_placement_rules: pruning action plans failed")
        try:
            rules, invalid = parse_rules(self._load_rules(audit))
            for name, reason in invalid:
                self.rule_status[name] = (INVALID, reason)
            self._moves = {}
            self._held = self._held_instances(audit)
            planned = self._plan(rules)
        except Exception:
            # never fail the audit: that would stop every rule for good
            LOG.exception("vm_placement_rules: planning failed, no moves")
            return
        for inst, src, dest in planned:
            self.add_action_migrate(inst, 'live', src, dest)
        for name, (state, reason) in sorted(self.rule_status.items()):
            LOG.info("vm_placement_rules: rule %s %s %s", name, state, reason)

    def post_execute(self):
        self.solution.model = self.compute_model
        LOG.debug(self.compute_model.to_string())
