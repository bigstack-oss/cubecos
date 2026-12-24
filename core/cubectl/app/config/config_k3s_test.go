package config

import (
	"database/sql"
	"os"
	"path"
	"strings"
	"testing"

	"cubectl/util"
	cubeTesting "cubectl/util/testing"
)

func runK3sContainer(ns *cubeTesting.Namespace) (*cubeTesting.Container, error) {
	if err := k3sWriteRegistriesFile(); err != nil {
		return nil, err
	}

	c := ns.NewContainer("docker.io/rancher/k3s:v1.19.5-k3s2")
	if err := c.RunDetach(
		[]string{
			//"-p", fmt.Sprintf("%d:%d", k3sPort, k3sPort),
			"--net=host",
			"-v", path.Dir(k3sRegistriesFile) + ":" + path.Dir(k3sRegistriesFile),
			"--privileged",
			//"--cgroupns=private",
			//"--security-opt", "label=disable",
		},
		"server",
		"--snapshotter=native",
		"--disable=traefik",
	); err != nil {
		return nil, err
	}

	// if err := util.CheckService("localhost", k3sPort, 10); err != nil {
	// 	return nil, err
	// }

	// Wait for /etc/rancher/k3s/k3s.yaml
	if err := util.Retry(
		func() error {
			// if _, _, err := c.Exec(nil, "ls", k3sConfigFile); err != nil {
			// 	return err
			// }

			if _, err := os.Stat(k3sConfigFile); os.IsNotExist(err) {
				return err
			}

			return nil
		},
		10,
	); err != nil {
		return nil, err
	}

	return c, nil
}

func TestCreateK3sDbIfNotExist(t *testing.T) {
	//t.Parallel()

	ns := cubeTesting.ContainerNS(t.Name())
	testClean := func() {
		ns.CleanupContainers()
		os.RemoveAll(path.Dir(mysqlSockFile))
	}
	testClean()
	t.Cleanup(testClean)

	if _, err := runMysqlContainer(ns, ""); err != nil {
		t.Fatal(err)
	}

	if err := createK3sDbIfNotExist("localhost"); err != nil {
		t.Fatal(err)
	}

	if db, err := sql.Open("mysql", getK3sMysqlDsn("localhost")); err != nil {
		t.Fatal(err)
	} else {
		defer db.Close()

		if err := db.Ping(); err != nil {
			t.Fatal(err)
		}
	}
}

var k3sTestLadder = []string{"v1.27.16+k3s1", "v1.28.15+k3s1", "v1.29.15+k3s1", "v1.30.14+k3s2", "v1.31.14+k3s1"}

const k3sTestFinal = k3sDataDir + K3sBin
const k3sTestFinalVersion = "v1.32.13+k3s1"

func k3sTestStep(v string) string {
	return k3sLadderDir + v + "/" + K3sBin
}

// k3sTestPick runs k3sPickBinary at a migration and fails the test on an error.
func k3sTestPick(t *testing.T, recorded string, ladder []string, final string) string {
	t.Helper()
	got, err := k3sPickBinary(true, recorded, ladder, final)
	if err != nil {
		t.Fatalf("record %q: unexpected error: %v", recorded, err)
	}
	return got
}

// k3sTestRefused checks k3sPickBinary refuses at a migration, saying <want>.
func k3sTestRefused(t *testing.T, recorded string, ladder []string, final string, want string) {
	t.Helper()
	got, err := k3sPickBinary(true, recorded, ladder, final)
	if err == nil {
		t.Fatalf("record %q: got %s, want an error", recorded, got)
	}
	if !strings.Contains(err.Error(), want) {
		t.Errorf("record %q: error %q does not say %q", recorded, err, want)
	}
}

func TestK3sPickBinary_NotMigration_InstallsFinal(t *testing.T) {
	for _, rec := range []string{"", "v1.26.6+k3s1", "v1.30.14+k3s2"} {
		// the final version is not read outside a migration, so its absence is no error
		got, err := k3sPickBinary(false, rec, k3sTestLadder, "")
		if err != nil || got != k3sTestFinal {
			t.Errorf("record %q: got %s, %v, want %s", rec, got, err, k3sTestFinal)
		}
	}
}

func TestK3sPickBinary_NoRecord_TreatsAs1266(t *testing.T) {
	if got, want := k3sTestPick(t, "", k3sTestLadder, k3sTestFinalVersion), k3sTestStep("v1.27.16+k3s1"); got != want {
		t.Errorf("got %s, want %s", got, want)
	}
}

func TestK3sPickBinary_Record130_InstallsNextMinor(t *testing.T) {
	if got, want := k3sTestPick(t, "v1.30.14+k3s2", k3sTestLadder, k3sTestFinalVersion), k3sTestStep("v1.31.14+k3s1"); got != want {
		t.Errorf("got %s, want %s", got, want)
	}
}

func TestK3sPickBinary_RecordFinalMinus1_InstallsFinal(t *testing.T) {
	if got := k3sTestPick(t, "v1.31.14+k3s1", k3sTestLadder, k3sTestFinalVersion); got != k3sTestFinal {
		t.Errorf("got %s, want %s", got, k3sTestFinal)
	}
}

func TestK3sPickBinary_RecordIsFinal_InstallsFinal(t *testing.T) {
	if got := k3sTestPick(t, "v1.32.13+k3s1", k3sTestLadder, k3sTestFinalVersion); got != k3sTestFinal {
		t.Errorf("got %s, want %s", got, k3sTestFinal)
	}
}

func TestK3sPickBinary_GarbageRecord_TreatsAs1266(t *testing.T) {
	for _, rec := range []string{"foo", "v2", "1.30"} {
		if got, want := k3sTestPick(t, rec, k3sTestLadder, k3sTestFinalVersion), k3sTestStep("v1.27.16+k3s1"); got != want {
			t.Errorf("record %q: got %s, want %s", rec, got, want)
		}
	}
}

// An image whose ladder starts above the server's next minor: the step would skip one.
var k3sTestShortLadder = []string{"v1.33.13+k3s2", "v1.34.13+k3s1"}

func TestK3sPickBinary_ShortLadder_StepsFromTheMinorBelow(t *testing.T) {
	if got, want := k3sTestPick(t, "v1.32.13+k3s1", k3sTestShortLadder, "v1.35.12+k3s1"), k3sTestStep("v1.33.13+k3s2"); got != want {
		t.Errorf("got %s, want %s", got, want)
	}
}

func TestK3sPickBinary_ShortLadder_RefusesToSkipAMinor(t *testing.T) {
	k3sTestRefused(t, "v1.31.14+k3s1", k3sTestShortLadder, "v1.35.12+k3s1", "last ran v1.31, and the image ships no v1.32 to step to before v1.33")
	k3sTestRefused(t, "v1.27.16+k3s1", k3sTestShortLadder, "v1.35.12+k3s1", "no v1.28")
}

func TestK3sPickBinary_ShortLadder_NoRecordIsRefused(t *testing.T) {
	// no record counts as v1.26.6, which the image cannot step from
	k3sTestRefused(t, "", k3sTestShortLadder, "v1.35.12+k3s1", "last ran v1.26")
}

func TestK3sPickBinary_NoLadder_RefusesToSkipToFinal(t *testing.T) {
	if got := k3sTestPick(t, "v1.34.13+k3s1", nil, "v1.35.12+k3s1"); got != k3sTestFinal {
		t.Errorf("got %s, want %s", got, k3sTestFinal)
	}
	k3sTestRefused(t, "v1.33.13+k3s2", nil, "v1.35.12+k3s1", "no v1.34 to step to before v1.35")
}

func TestK3sPickBinary_FinalUnreadable_Refused(t *testing.T) {
	k3sTestRefused(t, "v1.34.13+k3s1", k3sTestShortLadder, "", "cannot read the version")
}

func TestK3sIngressGate_AllFinal_True(t *testing.T) {
	if !k3sServersAt([]string{"v1.32.13+k3s1", "v1.32.13+k3s1"}, "v1.32.13+k3s1") {
		t.Error("got false, want true")
	}
}

func TestK3sIngressGate_MixedVersions_False(t *testing.T) {
	for _, vs := range [][]string{
		{"v1.32.13+k3s1", "v1.31.14+k3s1"},
		{"v1.27.16+k3s1", "v1.27.16+k3s1"},
		{},
	} {
		if k3sServersAt(vs, "v1.32.13+k3s1") {
			t.Errorf("%v: got true, want false", vs)
		}
	}
}

func TestK3sIngressGate_Upgrade(t *testing.T) {
	const old, cur = "ingress-nginx-4.7.1", "ingress-nginx-4.15.1"
	for _, c := range []struct {
		name                      string
		nsExists, force, migrated bool
		deployed                  string
		serversFinal, want        bool
	}{
		{"fresh install", false, false, false, "", false, true},
		{"force", true, true, false, cur, false, true},
		{"migration mid-ladder keeps the release", true, false, true, old, false, false},
		{"migration at the final k3s", true, false, true, old, true, true},
		{"ladder done, chart behind", true, false, false, old, true, true},
		{"chart behind, servers not final", true, false, false, old, false, false},
		{"nothing to do", true, false, false, cur, true, false},
	} {
		if got := k3sIngressShouldUpgrade(c.nsExists, c.force, c.migrated, c.deployed, cur, c.serversFinal); got != c.want {
			t.Errorf("%s: got %v, want %v", c.name, got, c.want)
		}
	}
}
