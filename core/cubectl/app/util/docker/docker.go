package docker

import (
	"cubectl/util"
	"fmt"
	"net/http"
	"time"

	"github.com/pkg/errors"
)

var (
	Skopeo            = "/usr/bin/skopeo"
	LocalRegistryPort = "5080"
	// the node's registry serves plain http; localhost is the endpoint k3s pulls
	// from (registries.yaml)
	LocalRegistry = "localhost:" + LocalRegistryPort
)

type Image struct {
	Registry string
	Name     string
	Tag      string
	LocalTar string
}

var manifestTypes = "application/vnd.docker.distribution.manifest.v2+json," +
	"application/vnd.docker.distribution.manifest.list.v2+json," +
	"application/vnd.oci.image.manifest.v1+json," +
	"application/vnd.oci.image.index.v1+json"

// ExistsInCubeRegistry reports whether the node's registry already serves this
// image:tag, so callers can skip an expensive load+push of what is there.
func ExistsInCubeRegistry(image Image) bool {
	url := fmt.Sprintf("http://%s/v2/%s/manifests/%s",
		LocalRegistry, image.Name, image.Tag)
	req, err := http.NewRequest(http.MethodHead, url, nil)
	if err != nil {
		return false
	}
	req.Header.Set("Accept", manifestTypes)

	client := &http.Client{Timeout: 10 * time.Second}
	resp, err := client.Do(req)
	if err != nil {
		return false
	}
	defer resp.Body.Close()

	return resp.StatusCode == http.StatusOK
}

// CubeRegistryReachable reports whether the node's registry answers at all.
func CubeRegistryReachable() error {
	client := &http.Client{Timeout: 5 * time.Second}
	resp, err := client.Get(fmt.Sprintf("http://%s/v2/", LocalRegistry))
	if err != nil {
		return errors.Wrap(err, "local registry unreachable")
	}
	resp.Body.Close()
	if resp.StatusCode != http.StatusOK {
		return errors.Errorf("local registry returned %s", resp.Status)
	}

	return nil
}

// PushImageToCubeRegistry copies the image from its saved tarball to the node's
// registry over plain http, as the other components' copy-images.sh do. docker
// push is not used: with docker 29.10 part of a push to localhost:5080 goes over
// https, which the registry does not serve.
func PushImageToCubeRegistry(image Image) error {
	src := fmt.Sprintf("docker-archive:%s:%s/%s:%s", image.LocalTar, image.Registry, image.Name, image.Tag)
	dst := fmt.Sprintf("docker://%s/%s:%s", LocalRegistry, image.Name, image.Tag)
	_, outErr, err := util.ExecCmd(Skopeo, "copy", "--dest-tls-verify=false", "--retry-times", "3", src, dst)
	if err != nil {
		return errors.Wrap(err, outErr)
	}

	return nil
}
