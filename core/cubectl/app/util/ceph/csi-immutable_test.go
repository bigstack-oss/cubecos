package ceph

import (
	"errors"
	"reflect"
	"strings"
	"testing"

	"cubectl/util/kube"

	corev1 "k8s.io/api/core/v1"
	storagev1 "k8s.io/api/storage/v1"
	apierrors "k8s.io/apimachinery/pkg/api/errors"
	metav1 "k8s.io/apimachinery/pkg/apis/meta/v1"
	"k8s.io/apimachinery/pkg/runtime"
	"k8s.io/client-go/kubernetes/fake"
	ktesting "k8s.io/client-go/testing"
)

func testStorageClass() *storagev1.StorageClass {
	policy := corev1.PersistentVolumeReclaimDelete
	mode := storagev1.VolumeBindingImmediate
	return &storagev1.StorageClass{ObjectMeta: metav1.ObjectMeta{Name: "ceph-rbd"}, Provisioner: "rbd.csi.ceph.com", ReclaimPolicy: &policy, VolumeBindingMode: &mode}
}

func testCSIDriver(attach bool) *storagev1.CSIDriver {
	return &storagev1.CSIDriver{ObjectMeta: metav1.ObjectMeta{Name: "cephfs.csi.ceph.com"}, Spec: storagev1.CSIDriverSpec{AttachRequired: &attach, VolumeLifecycleModes: []storagev1.VolumeLifecycleMode{storagev1.VolumeLifecyclePersistent}}}
}

const storageManifest = `apiVersion: storage.k8s.io/v1
kind: StorageClass
metadata:
  name: ceph-rbd
provisioner: rbd.csi.ceph.com
`
const driverManifest = `apiVersion: storage.k8s.io/v1
kind: CSIDriver
metadata:
  name: cephfs.csi.ceph.com
spec:
`

func TestStaleCsiObjects(t *testing.T) {
	tests := []struct {
		name     string
		manifest string
		live     []runtime.Object
		fields   []string
	}{
		{"new secret parameter", storageManifest + "parameters:\n  csi.storage.k8s.io/controller-publish-secret-name: csi-rbd-secret\n", []runtime.Object{testStorageClass()}, []string{"parameters"}},
		{"default storage fields", storageManifest + "parameters: {}\n", []runtime.Object{testStorageClass()}, nil},
		{"provisioner", strings.Replace(storageManifest, "rbd.csi.ceph.com", "different", 1), []runtime.Object{testStorageClass()}, []string{"provisioner"}},
		{"reclaim policy", storageManifest + "reclaimPolicy: Retain\n", []runtime.Object{testStorageClass()}, []string{"reclaimPolicy"}},
		{"binding mode", storageManifest + "volumeBindingMode: WaitForFirstConsumer\n", []runtime.Object{testStorageClass()}, []string{"volumeBindingMode"}},
		{"attach changed", driverManifest + "  attachRequired: true\n", []runtime.Object{testCSIDriver(false)}, []string{"spec.attachRequired"}},
		{"default attach", driverManifest, []runtime.Object{testCSIDriver(true)}, nil},
		{"empty lifecycle", driverManifest + "  volumeLifecycleModes: []\n", []runtime.Object{testCSIDriver(true)}, nil},
		{"lifecycle changed", driverManifest + "  volumeLifecycleModes: [Ephemeral]\n", []runtime.Object{testCSIDriver(true)}, []string{"spec.volumeLifecycleModes"}},
		{"absent", storageManifest + "---\n" + driverManifest, nil, nil},
		{"other and empty docs", "---\n\n---\n# empty\n---\nkind: Deployment\nmetadata:\n  name: ignored\n---\nkind: Secret\nmetadata:\n  name: ignored\n---\n", nil, nil},
	}
	for _, tt := range tests {
		t.Run(tt.name, func(t *testing.T) {
			clientset := fake.NewSimpleClientset(tt.live...)
			k := &kube.Helper{StorageClassClient: clientset.StorageV1().StorageClasses(), CSIDriverClient: clientset.StorageV1().CSIDrivers()}
			stale, err := staleCsiObjects(tt.manifest, k.GetStorageClass, k.GetCSIDriver)
			if err != nil {
				t.Fatal(err)
			}
			if tt.fields == nil {
				if len(stale) != 0 {
					t.Fatalf("unexpected stale objects: %+v", stale)
				}
			} else {
				if len(stale) != 1 || !reflect.DeepEqual(stale[0].Fields, tt.fields) {
					t.Fatalf("stale = %+v, want fields %v", stale, tt.fields)
				}
				wantKind, wantName := "StorageClass", "ceph-rbd"
				if strings.Contains(tt.manifest, "kind: CSIDriver") {
					wantKind, wantName = "CSIDriver", "cephfs.csi.ceph.com"
				}
				if stale[0].Kind != wantKind || stale[0].Name != wantName {
					t.Fatalf("wrong object: %+v", stale[0])
				}
			}
		})
	}
}

func TestDeleteStaleCsiObjects(t *testing.T) {
	keep := testStorageClass()
	keep.Name = "keep"
	keepDriver := testCSIDriver(true)
	keepDriver.Name = "keep-driver"
	clientset := fake.NewSimpleClientset(testStorageClass(), keep, testCSIDriver(false), keepDriver)
	k := &kube.Helper{StorageClassClient: clientset.StorageV1().StorageClasses(), CSIDriverClient: clientset.StorageV1().CSIDrivers()}
	manifest := storageManifest + "parameters:\n  new: value\n---\n" + driverManifest + "  attachRequired: true\n---\nkind: CSIDriver\nmetadata:\n  name: keep-driver\n---\nkind: StorageClass\nmetadata:\n  name: keep\nprovisioner: rbd.csi.ceph.com\n"
	if err := deleteStaleCsiObjects(k, manifest); err != nil {
		t.Fatal(err)
	}
	if _, err := k.GetStorageClass("ceph-rbd"); !apierrors.IsNotFound(err) {
		t.Fatalf("stale StorageClass remains: %v", err)
	}
	if _, err := k.GetStorageClass("keep"); err != nil {
		t.Fatalf("unchanged StorageClass: %v", err)
	}
	if _, err := k.GetCSIDriver("cephfs.csi.ceph.com"); !apierrors.IsNotFound(err) {
		t.Fatalf("stale CSIDriver remains: %v", err)
	}
	if _, err := k.GetCSIDriver("keep-driver"); err != nil {
		t.Fatalf("unchanged CSIDriver: %v", err)
	}
	var deleted []string
	for _, a := range clientset.Actions() {
		if a.GetVerb() == "delete" {
			deleted = append(deleted, a.(ktesting.DeleteAction).GetName())
		}
	}
	if !reflect.DeepEqual(deleted, []string{"ceph-rbd", "cephfs.csi.ceph.com"}) {
		t.Fatalf("deleted %v", deleted)
	}
}

func TestCsiGetErrorsPreventDeletion(t *testing.T) {
	clientset := fake.NewSimpleClientset(testStorageClass())
	want := errors.New("get failed")
	clientset.PrependReactor("get", "csidrivers", func(ktesting.Action) (bool, runtime.Object, error) { return true, nil, want })
	k := &kube.Helper{StorageClassClient: clientset.StorageV1().StorageClasses(), CSIDriverClient: clientset.StorageV1().CSIDrivers()}
	err := deleteStaleCsiObjects(k, storageManifest+"parameters:\n  new: value\n---\n"+driverManifest)
	if !errors.Is(err, want) {
		t.Fatalf("got %v, want %v", err, want)
	}
	for _, a := range clientset.Actions() {
		if a.GetVerb() == "delete" {
			t.Fatal("deleted before all gets succeeded")
		}
	}
	clientset.PrependReactor("get", "storageclasses", func(ktesting.Action) (bool, runtime.Object, error) { return true, nil, want })
	_, err = staleCsiObjects(storageManifest, k.GetStorageClass, k.GetCSIDriver)
	if !errors.Is(err, want) {
		t.Fatalf("StorageClass error = %v", err)
	}
}
