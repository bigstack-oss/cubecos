# Unit tests for the cube CD-ROM attach patch (cubecos#2294):
# api/openstack/compute/volume_attachments.py, its schema and the CD-ROM image
# check in compute/api.py in gazpacho_patch.
#
# Run against a node's gazpacho venv (nova already importable):
#   /opt/openstack-gazpacho/bin/python -m unittest test_cube_cdrom_attach -v

import unittest
from unittest import mock

import webob.exc

from nova.api.openstack import api_version_request
from nova.api.openstack.compute import volume_attachments
from nova.api.openstack import wsgi
from nova.compute import api as compute_api
from nova.compute import vm_states
from nova import exception
from nova import objects

objects.register_all()

SERVER = '11111111-1111-1111-1111-111111111111'
VOLUME = '22222222-2222-2222-2222-222222222222'
IMAGE = '33333333-3333-3333-3333-333333333333'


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
        get = mock.patch.object(volume_attachments.common, 'get_instance')
        self.get_instance = get.start()
        self.addCleanup(get.stop)
        multi = mock.patch.object(volume_attachments.common,
                                  'supports_multiattach_volume',
                                  return_value=True)
        multi.start()
        self.addCleanup(multi.stop)
        with mock.patch.object(volume_attachments.compute, 'API'), \
                mock.patch.object(volume_attachments.cinder, 'API'):
            self.controller = (
                volume_attachments.VolumeAttachmentController())
        self.controller.compute_api.attach_volume.return_value = '/dev/sda'
        self.controller.volume_api.get.return_value = {}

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

    def test_cdrom_attaches_async_from_2_101(self):
        result = self._create(vm_states.STOPPED, version='2.101',
                              device_type='cdrom')
        args, kwargs = self.controller.compute_api.attach_volume.call_args
        self.assertEqual('cdrom', kwargs['device_type'])
        self.assertEqual('sata', kwargs['disk_bus'])
        self.assertFalse(kwargs['needs_device_returned'])
        self.assertEqual(202, result.status_int)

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

    def _volume_from(self, owner, is_public):
        self.controller.volume_api.get.return_value = {
            'volume_image_metadata': {'image_id': IMAGE}}
        self.controller.compute_api.image_api.get.return_value = {
            'id': IMAGE, 'owner': owner, 'is_public': is_public}

    def test_cdrom_from_an_own_image(self):
        self._volume_from('p1', False)
        self._create(vm_states.STOPPED, device_type='cdrom')
        self.controller.compute_api.attach_volume.assert_called_once()

    def test_cdrom_from_a_public_image(self):
        self._volume_from('p2', True)
        self._create(vm_states.STOPPED, device_type='cdrom')
        self.controller.compute_api.attach_volume.assert_called_once()

    def test_cdrom_from_a_shared_image_is_refused(self):
        self._volume_from('p2', False)
        self.assertRaises(webob.exc.HTTPBadRequest, self._create,
                          vm_states.STOPPED, device_type='cdrom')
        self.controller.compute_api.attach_volume.assert_not_called()

    def test_cdrom_from_an_image_the_project_cannot_see_is_refused(self):
        self._volume_from('p2', False)
        self.controller.compute_api.image_api.get.side_effect = (
            exception.ImageNotFound(image_id=IMAGE))
        self.assertRaises(webob.exc.HTTPBadRequest, self._create,
                          vm_states.STOPPED, device_type='cdrom')
        self.controller.compute_api.attach_volume.assert_not_called()

    def test_disk_from_a_shared_image_is_not_checked(self):
        self._volume_from('p2', False)
        self._create(vm_states.ACTIVE, device_type='disk')
        self.controller.compute_api.attach_volume.assert_called_once()
        self.controller.volume_api.get.assert_not_called()


class TestCreateWithCdromImage(unittest.TestCase):
    """compute.API._validate_bdm, as called on server create."""

    def setUp(self):
        self.api = compute_api.API.__new__(compute_api.API)
        self.api.image_api = mock.Mock()
        self.api.volume_api = mock.Mock()
        self.context = mock.Mock(project_id='p1')

    def _image(self, owner, is_public):
        self.api.image_api.get.return_value = {
            'id': IMAGE, 'owner': owner, 'is_public': is_public}

    def _validate(self, owner, is_public, device_type='cdrom',
                  image_ref='', source='image'):
        self._image(owner, is_public)
        common = dict(snapshot_id=None, volume_type=None, guest_format=None,
                      destination_type='volume')
        second = dict(boot_index=None, device_type=device_type,
                      disk_bus='sata', volume_size=1, **common)
        volumes = {}
        if source == 'image':
            second.update(source_type='image', image_id=IMAGE,
                          volume_id=None)
        elif source == 'volume':
            second.update(source_type='volume', image_id=None,
                          volume_id=VOLUME)
            volumes[VOLUME] = {'id': VOLUME, 'volume_image_metadata': {
                'image_id': IMAGE}}
            # nova 33 reserves through compute.utils, not a method of the API
            reserve = mock.patch.object(compute_api.compute_utils,
                                        'check_attach_and_reserve_volume')
            self.reserve = reserve.start()
            self.addCleanup(reserve.stop)
        else:
            second.update(source_type='snapshot', image_id=None,
                          volume_id=None, snapshot_id='snap')
            self.api.volume_api.get_snapshot.return_value = {
                'size': 1, 'volume_id': VOLUME}
            self.api.volume_api.get.return_value = {
                'id': VOLUME, 'volume_image_metadata': {'image_id': IMAGE}}
        bdms = objects.BlockDeviceMappingList(objects=[
            objects.BlockDeviceMapping(
                boot_index=0, source_type='blank', device_type='disk',
                disk_bus='virtio', volume_size=10, image_id=None,
                volume_id=None, **common),
            objects.BlockDeviceMapping(**second),
        ])
        self.api._validate_bdm(
            self.context, {'image_ref': image_ref},
            {'ephemeral_gb': 0, 'swap': 0}, bdms, {}, volumes)

    def test_own_iso(self):
        self._validate('p1', False)

    def test_public_iso(self):
        self._validate('p2', True)

    def test_shared_iso_is_refused(self):
        self.assertRaises(exception.ImageUnacceptable, self._validate,
                          'p2', False)

    def test_shared_iso_that_is_also_the_boot_image_is_refused(self):
        self.assertRaises(exception.ImageUnacceptable, self._validate,
                          'p2', False, image_ref=IMAGE)

    def test_shared_image_as_a_disk_is_not_checked(self):
        self._validate('p2', False, device_type='disk')

    def test_volume_from_a_shared_iso_is_refused_before_it_is_reserved(self):
        self.assertRaises(exception.ImageUnacceptable, self._validate,
                          'p2', False, source='volume')
        self.reserve.assert_not_called()

    def test_volume_from_a_public_iso(self):
        self._validate('p2', True, source='volume')
        self.reserve.assert_called_once()

    def test_snapshot_from_a_shared_iso_is_refused(self):
        self.assertRaises(exception.ImageUnacceptable, self._validate,
                          'p2', False, source='snapshot')

    def test_volume_from_an_image_the_project_cannot_see_is_refused(self):
        self.api.image_api.get.side_effect = exception.ImageNotFound(
            image_id=IMAGE)
        self.assertRaises(exception.ImageUnacceptable, self._validate,
                          'p2', False, source='volume')


class TestBootFromIsoImage(unittest.TestCase):
    """An ISO as imageRef, on create or rebuild, is a CD-ROM to libvirt."""

    def setUp(self):
        self.api = compute_api.API.__new__(compute_api.API)
        for name in ('_check_metadata_properties_quota',
                     '_check_injected_file_quota',
                     '_detect_nonbootable_image_from_properties',
                     '_validate_flavor_image'):
            setattr(self.api, name, mock.Mock())
        self.context = mock.Mock(project_id='p1')

    def _check(self, disk_format, owner, is_public):
        image = {'id': IMAGE, 'disk_format': disk_format, 'owner': owner,
                 'is_public': is_public, 'properties': {}}
        # nova 33 ends the checks with the flavor's hw:sound_model
        flavor = mock.Mock()
        flavor.get.side_effect = lambda k, d=None: {} if k == 'extra_specs' else d
        self.api._checks_for_create_and_rebuild(
            self.context, IMAGE, image, flavor, {}, [], None, 0)

    def test_shared_iso_is_refused(self):
        self.assertRaises(exception.ImageUnacceptable, self._check,
                          'iso', 'p2', False)

    def test_own_and_public_iso(self):
        self._check('iso', 'p1', False)
        self._check('iso', 'p2', True)

    def test_shared_qcow2_is_not_checked(self):
        self._check('qcow2', 'p2', False)


class _Reached(Exception):
    pass


class TestRescueWithCdromImage(unittest.TestCase):
    """compute.API.rescue with a rescue image that goes in as a CD-ROM."""

    def setUp(self):
        self.api = compute_api.API.__new__(compute_api.API)
        self.api.image_api = mock.Mock()
        self.context = mock.Mock(project_id='p1', is_admin=False)
        self.instance = mock.Mock(
            uuid=SERVER, vm_state=vm_states.ACTIVE, task_state=None,
            locked=False, flavor={'extra_specs': {}},
            image_meta=mock.Mock(properties={}))
        # Past the image checks, rescue looks up the instance's BDMs.
        bdms = mock.patch.object(
            compute_api.objects.BlockDeviceMappingList,
            'get_by_instance_uuid', side_effect=_Reached)
        bdms.start()
        self.addCleanup(bdms.stop)

    def _rescue(self, owner, is_public, device):
        self.api.image_api.get.return_value = {
            'id': IMAGE, 'name': 'iso', 'owner': owner,
            'is_public': is_public, 'disk_format': 'iso',
            'container_format': 'bare', 'status': 'active',
            'properties': {'hw_rescue_device': device,
                           'hw_rescue_bus': 'sata'}}
        self.api.rescue(self.context, self.instance, rescue_image_ref=IMAGE)

    def test_shared_iso_as_a_cdrom_is_refused(self):
        self.assertRaises(exception.InstanceNotRescuable, self._rescue,
                          'p2', False, 'cdrom')

    def test_public_iso_as_a_cdrom(self):
        self.assertRaises(_Reached, self._rescue, 'p2', True, 'cdrom')

    def test_shared_iso_as_a_disk_is_not_checked(self):
        self.assertRaises(_Reached, self._rescue, 'p2', False, 'disk')


if __name__ == '__main__':
    unittest.main()
