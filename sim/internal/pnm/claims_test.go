package pnm

import (
	"os"
	"path/filepath"
	"strings"
	"testing"
)

// The manuscript's headline numbers were withdrawn: the shipped datapath is
// one FMA per node, the token rate is compute-bound, and the power model was
// locked to the 100 MHz testbench clock. These tests fail if any of the
// withdrawn figures reappear in the prose, so a later edit cannot quietly
// restore them.

func repoFile(t *testing.T, rel string) string {
	t.Helper()
	// sim/internal/pnm -> repo root
	p, err := filepath.Abs(filepath.Join("..", "..", "..", rel))
	if err != nil {
		t.Fatal(err)
	}
	b, err := os.ReadFile(p)
	if err != nil {
		t.Skipf("%s not readable: %v", rel, err)
	}
	return string(b)
}

// Withdrawn claims and the files they must not appear in.
//
// Three rounds of withdrawals are guarded here. The first: the headline
// throughput, TFLOPS and power figures did not match the RTL. The second:
// the power model that replaced them was itself wrong -- it scaled a
// 192-MAC per-cycle energy constant by the 1 GHz clock without changing the
// MAC count, which is what produced the 138 W figure. The third: the node
// carries TWO 64 GB modules, so the DRAM refresh term is 10 W, not 5 W. The
// physical model in optimize.go puts the node at ~19 W and the chassis at
// ~9.9 kW; DRAM refresh is ~52% of that fully-busy chassis (~93% at idle).
var withdrawnClaims = []struct {
	file  string
	claim string
}{
	{"paper/Paper.MD", "1.1$\\times10^{6}$ tokens/s"},
	{"paper/Paper.MD", "1.1$\\times10^{6}$ tok/s"},
	{"paper/Paper.MD", "270 fabric dispatches"},
	{"paper/Paper.MD", "only the token travels"},
	{"paper/Paper.MD", "10 KB of traffic"},
	{"paper/Paper.MD", "$\\approx$2.2 MB a token"},
	{"paper/Paper.MD", "138 W per node"},
	{"paper/Paper.MD", "$\\approx$138 W"},
	{"paper/Paper.MD", "90 kW per chassis"},
	{"paper/Paper.MD", "$\\approx$90 kW"},
	{"README.md", "~90 kW"},
	{"README.md", "~138 W per node"},
	{"README.md", "only\n   tokens travel"},
	{"docs/pnm.md", "~90 kW"},
	{"docs/pnm.md", "~138 W per node"},
	{"docs/pnm.md", "1.1M tok/s"},
	{"docs/pnm.md", "270 dispatches/token"},
	{"docs/pnm.md", "idle 1.15 W + MAC 8.7 W + DRAM"},
}

func TestWithdrawnClaimsStayWithdrawn(t *testing.T) {
	cache := map[string]string{}
	for _, c := range withdrawnClaims {
		txt, ok := cache[c.file]
		if !ok {
			txt = repoFile(t, c.file)
			cache[c.file] = txt
		}
		if strings.Contains(txt, c.claim) {
			t.Errorf("%s still contains the withdrawn claim %q", c.file, c.claim)
		}
	}
}

// The replacement figures must be present, so the test above cannot be
// satisfied by deleting the paragraph.
func TestCorrectedClaimsPresent(t *testing.T) {
	md := repoFile(t, "paper/Paper.MD")
	for _, want := range []string{
		"197 TFLOPS FP64 as specified",
		"1.024 TFLOPS",
		"19 W per node",
		"9.9 kW per chassis",
		"540 hidden-state flits",
		"0.2 tokens/s",
		"3.4.1 Power: where the watts go",
		"52%",
	} {
		if !strings.Contains(md, want) {
			t.Errorf("paper/Paper.MD is missing the corrected figure %q", want)
		}
	}
	rd := repoFile(t, "README.md")
	for _, want := range []string{
		"197 TFLOPS", "1.024 TFLOPS", "~19 W per node", "~9.9 kW",
		"compute-bound", "DRAM refresh",
	} {
		if !strings.Contains(rd, want) {
			t.Errorf("README.md is missing the corrected figure %q", want)
		}
	}
	pnm := repoFile(t, "docs/pnm.md")
	for _, want := range []string{"~19 W per node", "~9.9 kW per chassis", "52%", "DRAM refresh"} {
		if !strings.Contains(pnm, want) {
			t.Errorf("docs/pnm.md is missing the corrected figure %q", want)
		}
	}
}
