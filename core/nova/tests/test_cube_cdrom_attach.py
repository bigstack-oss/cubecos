# Unit tests for the cube CD-ROM attach patch (cubecos#2294):
# api/openstack/compute/volumes.py and schemas/volumes.py in epoxy_patch.
#
# Run against a node's epoxy venv (nova already importable):
#   /opt/openstack-epoxy/bin/python -m unittest test_cube_cdrom_attach -v

import unittest
from unittest import mock

import webob.exc

from nova.api.openstack import api_version_request
from nova.api.openstack.compute import volumes
from nova.api.openstack import wsgi
from nova.compute import vm_states
from nova import exception

SERVER = '11111111-1111-1111-1111-111111111111'
VOLUME = '22222222-2222-2222-2222-222222222222'


def _req(version, method='POST'):
    req = wsgi.Request.blank('/v2.1/servers/%s/os-volume_attachments' % SERVER)
    req.method = method
    req.api_version_request = api_version_request.APIVersionRequest(version)
    req.environ['nova.context'] = mock.Mock(project_id='p1')
    return req


def _instance(vm_state):
    return mock.Mock(uuid=SERVER, project_id='p1', vm_state=vm_state)


class TestAttachCdrom(unittest.TestCase):

    def setUp(self):
        get = mock.patch.object(volumes.common, 'get_instance')
        self.get_instance = get.start()
        self.addCleanup(get.stop)
        multi = mock.patch.object(volumes.common,
                                  'supports_multiattach_volume',
                                  return_value=True)
        multi.start()
        self.addCleanup(multi.stop)
        with mock.patch.object(volumes.compute, 'API'), \
                mock.patch.object(volumes.cinder, 'API'):
            self.controller = volumes.VolumeAttachmentController()
        self.controller.compute_api.attach_volume.return_value = '/dev/sda'

    def _create(self, vm_state, version='2.79', **attachment):
        self.get_instance.return_value = _instance(vm_state)
        body = {'volumeAttachment': dict(volumeId=VOLUME, **attachment)}
        return self.controller.create(_req(version), SERVER, body=body)

    def test_cdrom_attaches_to_a_stopped_instance(self):
        result = self._create(vm_states.STOPPED, device_type='cdrom',
                              delete_on_termination=True)
        args, kwargs = self.controller.compute_api.attach_volume.call_args
        self.assertEqual('cdrom', kwargs['device_type'])
        self.assertEqual('sata', kwargs['disk_bus'])
        self.assertTrue(kwargs['delete_on_termination'])
        self.assertEqual('/dev/sda', result['volumeAttachment']['device'])

    def test_cdrom_refused_while_the_instance_runs(self):
        self.assertRaises(webob.exc.HTTPConflict, self._create,
                          vm_states.ACTIVE, device_type='cdrom')
        self.controller.compute_api.attach_volume.assert_not_called()

    def test_disk_still_attaches_to_a_running_instance(self):
        self._create(vm_states.ACTIVE, device_type='disk')
        args, kwargs = self.controller.compute_api.attach_volume.call_args
        self.assertEqual('disk', kwargs['device_type'])
        self.assertNotIn('disk_bus', kwargs)

    def test_no_device_type_calls_nova_as_before(self):
        self._create(vm_states.ACTIVE)
        args, kwargs = self.controller.compute_api.attach_volume.call_args
        self.assertNotIn('device_type', kwargs)

    def test_unknown_device_type_is_invalid(self):
        self.assertRaises(exception.ValidationError, self._create,
                          vm_states.STOPPED, device_type='floppy')

    def test_device_type_needs_2_79(self):
        self.assertRaises(exception.ValidationError, self._create,
                          vm_states.STOPPED, version='2.78',
                          device_type='cdrom')


class TestDetachCdrom(unittest.TestCase):

    def setUp(self):
        get = mock.patch.object(volumes.common, 'get_instance')
        self.get_instance = get.start()
        self.addCleanup(get.stop)
        bdm = mock.patch.object(
            volumes.objects.BlockDeviceMapping, 'get_by_volume_and_instance')
        self.get_bdm = bdm.start()
        self.addCleanup(bdm.stop)
        with mock.patch.object(volumes.compute, 'API'), \
                mock.patch.object(volumes.cinder, 'API'):
            self.controller = volumes.VolumeAttachmentController()

    def _delete(self, vm_state, device_type):
        self.get_instance.return_value = _instance(vm_state)
        self.get_bdm.return_value = mock.Mock(is_root=False,
                                              device_type=device_type)
        self.controller.delete(_req('2.79', 'DELETE'), SERVER, VOLUME)

    def test_cdrom_detaches_from_a_stopped_instance(self):
        self._delete(vm_states.STOPPED, 'cdrom')
        self.controller.compute_api.detach_volume.assert_called_once()

    def test_cdrom_detach_refused_while_the_instance_runs(self):
        self.assertRaises(webob.exc.HTTPConflict, self._delete,
                          vm_states.ACTIVE, 'cdrom')
        self.controller.compute_api.detach_volume.assert_not_called()

    def test_disk_still_detaches_from_a_running_instance(self):
        self._delete(vm_states.ACTIVE, 'disk')
        self.controller.compute_api.detach_volume.assert_called_once()


if __name__ == '__main__':
    unittest.main()
