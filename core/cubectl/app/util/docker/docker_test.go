package docker

import (
	"net/http"
	"net/http/httptest"
	"os"
	"path/filepath"
	"strings"
	"testing"
)

func withRegistry(t *testing.T, h http.HandlerFunc) {
	srv := httptest.NewServer(h)
	old := LocalRegistry
	LocalRegistry = strings.TrimPrefix(srv.URL, "http://")
	t.Cleanup(func() { LocalRegistry = old; srv.Close() })
}

func TestCubeRegistryReachable(t *testing.T) {
	withRegistry(t, func(w http.ResponseWriter, r *http.Request) {
		if r.URL.Path != "/v2/" {
			w.WriteHeader(http.StatusNotFound)
		}
	})
	if err := CubeRegistryReachable(); err != nil {
		t.Fatalf("want reachable, got %v", err)
	}
}

func TestCubeRegistryUnreachable(t *testing.T) {
	old := LocalRegistry
	LocalRegistry = "127.0.0.1:1"
	t.Cleanup(func() { LocalRegistry = old })
	if err := CubeRegistryReachable(); err == nil {
		t.Fatal("want error for a closed port")
	}
}

func TestExistsInCubeRegistry(t *testing.T) {
	withRegistry(t, func(w http.ResponseWriter, r *http.Request) {
		if r.Method != http.MethodHead || r.URL.Path != "/v2/cephcsi/cephcsi/manifests/v3.13.1" {
			w.WriteHeader(http.StatusNotFound)
		}
	})
	if !ExistsInCubeRegistry(Image{Name: "cephcsi/cephcsi", Tag: "v3.13.1"}) {
		t.Fatal("want present image found")
	}
	if ExistsInCubeRegistry(Image{Name: "cephcsi/cephcsi", Tag: "v0"}) {
		t.Fatal("want missing image not found")
	}
}

// fakeSkopeo stands in for skopeo: it records its arguments and exits with rc.
func fakeSkopeo(t *testing.T, rc string) string {
	dir := t.TempDir()
	args := filepath.Join(dir, "args")
	bin := filepath.Join(dir, "skopeo")
	script := "#!/bin/sh\nprintf '%s\\n' \"$@\" > " + args + "\necho 'copy failed' >&2\nexit " + rc + "\n"
	if err := os.WriteFile(bin, []byte(script), 0o755); err != nil {
		t.Fatal(err)
	}
	old := Skopeo
	Skopeo = bin
	t.Cleanup(func() { Skopeo = old })
	return args
}

var csiImage = Image{
	Registry: "quay.io",
	Name:     "cephcsi/cephcsi",
	Tag:      "v3.16.3",
	LocalTar: "/opt/k3s/ceph-csi/ceph-csi.tar",
}

func TestPushImageToCubeRegistryCopiesOverHttp(t *testing.T) {
	args := fakeSkopeo(t, "0")
	if err := PushImageToCubeRegistry(csiImage); err != nil {
		t.Fatalf("want no error, got %v", err)
	}
	got, err := os.ReadFile(args)
	if err != nil {
		t.Fatalf("skopeo was not run: %v", err)
	}
	want := strings.Join([]string{
		"copy",
		"--dest-tls-verify=false",
		"--retry-times",
		"3",
		"docker-archive:/opt/k3s/ceph-csi/ceph-csi.tar:quay.io/cephcsi/cephcsi:v3.16.3",
		"docker://localhost:5080/cephcsi/cephcsi:v3.16.3",
	}, "\n") + "\n"
	if string(got) != want {
		t.Fatalf("skopeo args:\n%s\nwant:\n%s", got, want)
	}
}

func TestPushImageToCubeRegistryReportsFailure(t *testing.T) {
	fakeSkopeo(t, "1")
	err := PushImageToCubeRegistry(csiImage)
	if err == nil || !strings.Contains(err.Error(), "copy failed") {
		t.Fatalf("want skopeo's stderr in the error, got %v", err)
	}
}
