package ceph

import (
	"encoding/json"
	"io"
	"maps"
	"slices"
	"strings"

	"cubectl/util/helm"
	"cubectl/util/kube"

	"github.com/pkg/errors"
	"go.uber.org/zap"
	corev1 "k8s.io/api/core/v1"
	storagev1 "k8s.io/api/storage/v1"
	apierrors "k8s.io/apimachinery/pkg/api/errors"
	metav1 "k8s.io/apimachinery/pkg/apis/meta/v1"
	"k8s.io/apimachinery/pkg/util/yaml"
)

type staleCsiObject struct {
	Kind   string
	Name   string
	Fields []string
}

func valueOr[T any](value *T, fallback T) T {
	if value == nil {
		return fallback
	}
	return *value
}

func lifecycleModes(modes []storagev1.VolumeLifecycleMode) []storagev1.VolumeLifecycleMode {
	if len(modes) == 0 {
		return []storagev1.VolumeLifecycleMode{storagev1.VolumeLifecyclePersistent}
	}
	return modes
}

func staleCsiObjects(manifest string,
	getStorageClass func(string) (*storagev1.StorageClass, error),
	getCSIDriver func(string) (*storagev1.CSIDriver, error),
) ([]staleCsiObject, error) {
	var stale []staleCsiObject
	decoder := yaml.NewYAMLOrJSONDecoder(strings.NewReader(manifest), 4096)
	for {
		var raw json.RawMessage
		if err := decoder.Decode(&raw); err != nil {
			if err == io.EOF {
				return stale, nil
			}
			return nil, errors.Wrapf(err, "Failed to decode csi manifest")
		}
		if len(raw) == 0 {
			continue
		}
		var meta metav1.TypeMeta
		if err := json.Unmarshal(raw, &meta); err != nil {
			return nil, errors.Wrapf(err, "Failed to parse csi manifest")
		}
		var name string
		var fields []string
		switch meta.Kind {
		case "StorageClass":
			var desired storagev1.StorageClass
			if err := json.Unmarshal(raw, &desired); err != nil {
				return nil, errors.Wrapf(err, "Failed to parse csi manifest")
			}
			name = desired.Name
			live, err := getStorageClass(name)
			if apierrors.IsNotFound(err) {
				continue
			}
			if err != nil {
				return nil, errors.Wrapf(err, "Failed to get StorageClass %s", name)
			}
			if !maps.Equal(desired.Parameters, live.Parameters) {
				fields = append(fields, "parameters")
			}
			if desired.Provisioner != live.Provisioner {
				fields = append(fields, "provisioner")
			}
			if valueOr(desired.ReclaimPolicy, corev1.PersistentVolumeReclaimDelete) != valueOr(live.ReclaimPolicy, corev1.PersistentVolumeReclaimDelete) {
				fields = append(fields, "reclaimPolicy")
			}
			if valueOr(desired.VolumeBindingMode, storagev1.VolumeBindingImmediate) != valueOr(live.VolumeBindingMode, storagev1.VolumeBindingImmediate) {
				fields = append(fields, "volumeBindingMode")
			}
		case "CSIDriver":
			var desired storagev1.CSIDriver
			if err := json.Unmarshal(raw, &desired); err != nil {
				return nil, errors.Wrapf(err, "Failed to parse csi manifest")
			}
			name = desired.Name
			live, err := getCSIDriver(name)
			if apierrors.IsNotFound(err) {
				continue
			}
			if err != nil {
				return nil, errors.Wrapf(err, "Failed to get CSIDriver %s", name)
			}
			if valueOr(desired.Spec.AttachRequired, true) != valueOr(live.Spec.AttachRequired, true) {
				fields = append(fields, "spec.attachRequired")
			}
			if !slices.Equal(lifecycleModes(desired.Spec.VolumeLifecycleModes), lifecycleModes(live.Spec.VolumeLifecycleModes)) {
				fields = append(fields, "spec.volumeLifecycleModes")
			}
		default:
			continue
		}
		if len(fields) > 0 {
			stale = append(stale, staleCsiObject{Kind: meta.Kind, Name: name, Fields: fields})
		}
	}
}

// Delete immutable-field conflicts; Helm recreates missing objects on upgrade.
func deleteStaleCsiObjects(k *kube.Helper, manifest string) error {
	stale, err := staleCsiObjects(manifest, k.GetStorageClass, k.GetCSIDriver)
	if err != nil {
		return err
	}
	for _, obj := range stale {
		zap.S().Infof("Recreating %s %s: immutable fields changed: %s", obj.Kind, obj.Name, strings.Join(obj.Fields, ", "))
		switch obj.Kind {
		case "StorageClass":
			err = k.DeleteStorageClass(obj.Name)
		case "CSIDriver":
			err = k.DeleteCSIDriver(obj.Name)
		}
		if err != nil && !apierrors.IsNotFound(err) {
			return errors.Wrapf(err, "Failed to delete %s %s", obj.Kind, obj.Name)
		}
	}
	return nil
}

func prepareCsiUpgrade(h *helm.Helper, releaseName, namespace string) error {
	manifest, err := h.RenderUpgradeManifest(releaseName, namespace)
	if err != nil || manifest == "" {
		return err
	}
	k, err := kube.NewClient(kube.AuthType(kube.OutOfClusterAuth), kube.AuthFile(kube.K3sConfigFile))
	if err != nil {
		return errors.Wrapf(err, "Failed to create kube client")
	}
	k.SetStorageClassClient()
	k.SetCSIDriverClient()
	return deleteStaleCsiObjects(k, manifest)
}
