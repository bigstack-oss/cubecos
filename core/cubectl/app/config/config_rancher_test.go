package config

import (
	"fmt"
	"io/ioutil"
	"os"
	"path"
	"strings"
	"testing"

	"github.com/stretchr/testify/assert"

	"cubectl/util"
	cubeSettings "cubectl/util/settings"
	cubeTesting "cubectl/util/testing"
)

const (
	keycloakSamlMetadataFile = "/etc/keycloak/saml-metadata.xml"
)

func runRancherContainer(ns *cubeTesting.Namespace) (*cubeTesting.Container, error) {
	if err := genSelfSignCerts(); err != nil {
		return nil, err
	}

	c := ns.NewContainer("localhost/bigstack/rancher:v2.5.7")
	if err := c.RunDetach([]string{
		"-p", fmt.Sprintf("%d:%d", k3sIngressHttpsPort, 443),
		//"--add-host=releases.rancher.com:127.0.0.1",
		"-v", certFile + ":/etc/rancher/ssl/cert.pem",
		"-v", keyFile + ":/etc/rancher/ssl/key.pem",
		"-v", certFile + ":/etc/rancher/ssl/cacerts.pem",
		"--privileged",
		//"--cgroupns=private",
	}); err != nil {
		return nil, err
	}

	if err := util.CheckService("localhost", k3sIngressHttpsPort, 10); err != nil {
		return nil, err
	}

	//time.Sleep(5 * time.Second)

	return c, nil
}

// func rancherRegistryTest(imgsFile string) error {
// 	var cmd *exec.Cmd
// 	cmd = exec.Command(rancherImagesScript, "pull", imgsFile)
// 	cmd.Dir = rancherDataDir
// 	if err := cmd.Run(); err != nil {
// 		return errors.WithStack(err)
// 	}

// 	if _, _, err := util.ExecCmd(rancherImagesScript, "push", strings.TrimSuffix(imgsFile, ".txt")); err != nil {
// 		return errors.WithStack(err)
// 	}

// 	// Test if images are pushed on registry
// 	if err := dockerCheckImage(imgsFile); err != nil {
// 		return errors.WithStack(err)
// 	}

// 	return nil
// }

// func TestConfigRancherRegistry(t *testing.T) {
// 	t.Parallel()

// 	ns := cubeTesting.ContainerNS(t.Name())
// 	testClean := func() {
// 		ns.CleanupContainers()
// 		os.RemoveAll(rancherDataDir)
// 	}
// 	testClean()
// 	t.Cleanup(testClean)

// 	registry := ns.NewContainer("registry:2")
// 	if err := registry.RunDetach([]string{
// 		"--publish=" + strconv.Itoa(dockerRegistryPort) + ":5000",
// 	}); err != nil {
// 		t.Fatal(err)
// 	}

// 	os.MkdirAll(rancherDataDir, 0755)
// 	if _, _, err := util.ExecCmd("ln", "-sf", "/root/workspace/cube/core/rancher/copy-images.sh", rancherDataDir); err != nil {
// 		t.Fatal(err)
// 	}

// 	t.Run("RancherBaseImages", func(t *testing.T) {
// 		t.SkipNow()
// 		t.Parallel()

// 		if _, _, err := util.ExecCmd("ln", "-sf", "/root/workspace/cube/core/rancher/images.txt", rancherDataDir); err != nil {
// 			t.Fatal(err)
// 		}

// 		if err := rancherRegistryTest(rancherImagesFile); err != nil {
// 			t.Fatal(err)
// 		}
// 	})

// 	t.Run("CustomImages", func(t *testing.T) {
// 		t.Parallel()

// 		if err := ioutil.WriteFile(
// 			rancherDataDir+"/test-images.txt", []byte(
// 				"busybox\n"+
// 					"rancher/pause:3.1\n",
// 			),
// 			0644,
// 		); err != nil {
// 			t.Fatal(err)
// 		}

// 		if err := rancherRegistryTest(rancherDataDir + "/test-images.txt"); err != nil {
// 			t.Fatal(err)
// 		}
// 	})

// }

func TestConfigRancher(t *testing.T) {
	ns := cubeTesting.ContainerNS(t.Name())
	if testClean(t, func() {
		ns.CleanupContainers()
		os.RemoveAll(path.Dir(keycloakSamlMetadataFile))
		os.RemoveAll(certsDir)
		resetHost()
	}) {
		return
	}

	localIP, err := getIfaceIP("eth0")
	if err != nil {
		t.Fatal(err)
	}

	if err := cubeSettings.LoadMap(
		map[string]string{
			"cubesys.role":       "control",
			"cubesys.management": "eth0",
			"net.if.addr.eth0":   localIP,
		},
	); err != nil {
		t.Fatal(err)
	}

	// For cube-controller
	if err := commitHost(); err != nil {
		t.Fatal(err)
	}

	if _, err := ns.RunEtcdContainer(); err != nil {
		t.Fatal(err)
	}

	if _, err := runRancherContainer(ns); err != nil {
		t.Fatal(err)
	}

	// os.MkdirAll(certsDir, 0755)
	// _ = ioutil.WriteFile(certFile, []byte{}, 0644)
	// _ = ioutil.WriteFile(keyFile, []byte{}, 0644)
	os.MkdirAll(path.Dir(keycloakSamlMetadataFile), 0755)
	ioutil.WriteFile(keycloakSamlMetadataFile, []byte{}, 0644)

	if err := terraformExec("apply", "rancher", []string{"cube_controller=" + cubeSettings.GetControllerIp()}, []string{}); err != nil {
		t.Fatal(err)
	}

	if err := rancherConfigInit(); err != nil {
		t.Fatal(err)
	}

	t.Run("CliLogin", func(t *testing.T) {
		t.Parallel()

		if err := rancherCliLogin(); err != nil {
			t.Fatal(err)
		}

		// Test server-url
		if out, _, err := util.ExecCmd(rancherCliBin,
			"settings", "get", "server-url",
			"--format", `{{.Setting.Value}}`,
		); err != nil {
			t.Fatal(err)
		} else {
			assert.Equal(t, fmt.Sprintf("https://%s:%d", localIP, k3sIngressHttpsPort), strings.TrimSuffix(out, "\n"))
		}
	})
}

// rancher's provider writes cube_controller into server-url, which downstream clusters
// registered with, so it stays on the control VIP while an FQDN is set; only the sign-on
// moves to the FQDN (#2568).
func TestRancherTerraformVars(t *testing.T) {
	prev := map[string]string{}
	for _, k := range cubeSettings.V().AllKeys() {
		prev[k] = cubeSettings.V().GetString(k)
	}
	t.Cleanup(func() { cubeSettings.LoadMap(prev) })

	ha := map[string]string{
		"cubesys.role":        "control-converged",
		"cubesys.ha":          "true",
		"cubesys.control.vip": "192.0.2.100",
	}
	if err := cubeSettings.LoadMap(ha); err != nil {
		t.Fatal(err)
	}
	assert.Equal(t, []string{"cube_controller=192.0.2.100", "public_host=192.0.2.100"}, rancherTerraformVars())

	ha["cubesys.fqdn"] = "cos.example.test"
	if err := cubeSettings.LoadMap(ha); err != nil {
		t.Fatal(err)
	}
	assert.Equal(t, []string{"cube_controller=192.0.2.100", "public_host=cos.example.test"}, rancherTerraformVars())
}

func TestRancherLeavesUpgradeToLadder(t *testing.T) {
	for _, c := range []struct {
		deployed, shipped string
		want              bool
	}{
		{"rancher-2.11.19", "rancher-2.16.0", true}, // minors apart: the ladder
		{"rancher-2.15.5", "rancher-2.16.0", true},  // one minor is still the ladder's
		{"rancher-2.16.0", "rancher-2.16.1", false}, // a patch upgrades here
		{"rancher-2.16.0", "rancher-2.16.0", false}, // nothing to move
		{"rancher-2.17.0", "rancher-2.16.0", false}, // newer than the image: left to helm as before
		{"", "rancher-2.16.0", false},               // fresh install
		{"rancher-2.11.19", "", false},              // no shipped chart
		{"cattle-2.11.19", "rancher-2.16.0", false}, // not a rancher chart
	} {
		assert.Equal(t, c.want, rancherLeavesUpgradeToLadder(c.deployed, c.shipped), "%s -> %s", c.deployed, c.shipped)
	}
}

func TestRancherChartOf(t *testing.T) {
	for _, c := range []struct {
		list, want string
		wantErr    bool
	}{
		{`[{"name":"rancher","chart":"rancher-2.11.19","status":"failed"}]`, "rancher-2.11.19", false},
		{"[]", "", false}, // no release: a fresh install
		{"", "", true},    // no answer is not a fresh install
		{"Error: Kubernetes cluster unreachable", "", true},
	} {
		got, err := rancherChartOf(c.list)
		assert.Equal(t, c.want, got, "%q", c.list)
		assert.Equal(t, c.wantErr, err != nil, "%q", c.list)
	}
}
