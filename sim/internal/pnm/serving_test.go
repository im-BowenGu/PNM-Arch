package pnm

import (
	"math"
	"testing"
)

func TestServingModelShapes(t *testing.T) {
	m := DefaultServingModel()
	if m.HiddenBytes() != 5632 {
		t.Errorf("hidden bytes = %d, want 5632", m.HiddenBytes())
	}
	if m.OneWayFlits() != ActivationFlitsPerToken || m.OneWayFlits() != 540 {
		t.Errorf("flits/token = %v, want 540", m.OneWayFlits())
	}
	wantBytes := 540.0 * float64(5632+wireFramingBytes)
	if m.BytesPerToken() != wantBytes {
		t.Errorf("bytes/token = %v, want %v", m.BytesPerToken(), wantBytes)
	}
	// Must not collapse back to the 32-byte token-id model (~10 KB/token).
	if m.BytesPerToken() < 1e6 {
		t.Errorf("bytes/token = %v, still kilobyte-class", m.BytesPerToken())
	}
}

func TestServingModelBindsOnCompute(t *testing.T) {
	m := DefaultServingModel()
	compute := m.ComputeTokPerSec()
	spine := m.SpineTokPerSec()
	if compute <= 0 || compute >= 1 {
		t.Errorf("shipped compute tok/s = %v, want (0,1)", compute)
	}
	if spine < 8e5 || spine > 9e5 {
		t.Errorf("spine tok/s = %v, want ~8.4e5", spine)
	}
	ceil, why := m.CeilingTokPerSec()
	if ceil != compute || why == "spine" {
		t.Errorf("ceiling = %v (%s), want compute", ceil, why)
	}
	// The withdrawn 1.1e6 figure is not a serving rate of this datapath.
	if ceil > 1e3 {
		t.Errorf("ceiling %v still in the old 1e6 regime", ceil)
	}
}

func TestShippedFP64IsOneMAC(t *testing.T) {
	got := DefaultServingModel().FP64TFLOPS(512)
	if math.Abs(got-1.024) > 1e-9 {
		t.Errorf("FP64 TFLOPS = %v, want 1.024 (512 nodes x 1 FMA x 2 FLOP x 1 GHz)", got)
	}
}
