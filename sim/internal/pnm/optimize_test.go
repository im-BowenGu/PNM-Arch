package pnm

import (
	"math"
	"testing"
)

// The power story of this machine, as a machine-checked model.
//
// Three results are worth locking down, because each one is a design
// decision rather than a number:
//
//  1. The chassis power floor is DRAM refresh, and refresh is proportional to
//     CAPACITY. It does not shrink when the machine is idle, so throughput
//     that does not cost power is free -- and conversely, the floor is the
//     only thing that really sets the watts.
//  2. A 192-MAC BF16 array costs ~8% of that floor; a 192-lane FP64
//     array costs more than the floor. The precision choice is a power
//     decision.
//  3. The MoE gate is a serial dot product. Left at one MAC it caps the
//     machine no matter how wide the compute nodes are, and widening it is
//     free.

func TestNodeTechRefreshFloorDominates(t *testing.T) {
	tech := DefaultNodeTech()
	m := DefaultServingModel()
	bf := WgtEncodings()[0]

	// 512 nodes x 2 modules x 5 W. The pre-correction 15 W/node budget
	// counted ONE module's 5 W on a two-module node.
	wantRefresh := 512.0 * 2 * 5.0
	if wantRefresh != 5120 {
		t.Fatalf("refresh floor = %v W, want 5120", wantRefresh)
	}

	r := AnalyzeConfig(m, tech, 512, OptimizeConfig{
		MACs: 192, GateMACs: 192, Batch: 1, Format: bf, DistinctExperts: 8,
	})
	if r.FixedW <= 0 {
		t.Fatal("fixed power must be positive")
	}
	// The refresh floor dominates the fixed term.
	if r.FixedW < wantRefresh {
		t.Errorf("fixed power %v W is below the refresh floor %v W", r.FixedW, wantRefresh)
	}
	// The refresh floor dominates: it is the largest single term, and the
	// traffic terms stay under a third of the chassis. (At the aggregate
	// rate the traffic term is mostly weight streaming, not fabric: 39,872
	// tok/s x 2.9 GB/token is 1.1 TB/s of DRAM reads.)
	if r.FixedW < 0.6*r.ChassisW {
		t.Errorf("refresh floor %v W is not the dominant term of a %v W chassis",
			r.FixedW, r.ChassisW)
	}
	if r.TrafficW > 0.3*r.ChassisW {
		t.Errorf("traffic power %v W is >30%% of the %v W chassis", r.TrafficW, r.ChassisW)
	}
}

// The spatial layout is the machine's real throughput: the 512 nodes and the
// 30 gates are independent, so concurrent requests do not wait for each
// other. The single-request rate is a latency number.
func TestAggregateBeatsSingleStream(t *testing.T) {
	m := DefaultServingModel()
	tech := DefaultNodeTech()
	bf := WgtEncodings()[0]

	asBuilt := AnalyzeConfig(m, tech, 512, OptimizeConfig{
		MACs: 1, GateMACs: 1, Batch: 1, Format: bf, DistinctExperts: 8,
	})
	if asBuilt.AggregateTokPSec <= asBuilt.SingleStreamTokPSec {
		t.Errorf("aggregate %v must exceed the single-stream %v",
			asBuilt.AggregateTokPSec, asBuilt.SingleStreamTokPSec)
	}
	// 512 independent nodes: the as-built machine still sustains hundreds of
	// tokens per second in aggregate, not the 0.2 of one request alone.
	if asBuilt.AggregateTokPSec < 100 || asBuilt.AggregateTokPSec > 400 {
		t.Errorf("as-built aggregate = %v tok/s, want 100-400", asBuilt.AggregateTokPSec)
	}
	// Saturating it needs concurrency, and that concurrency is the price.
	if asBuilt.StreamsToSaturate < 100 {
		t.Errorf("streams to saturate = %v, want >= 100", asBuilt.StreamsToSaturate)
	}

	// A 192-MAC node and gate: the aggregate rises by ~192x, the single
	// stream by ~192x too, and the power barely moves.
	wide := AnalyzeConfig(m, tech, 512, OptimizeConfig{
		MACs: 192, GateMACs: 192, Batch: 1, Format: bf, DistinctExperts: 8,
	})
	if wide.AggregateTokPSec < 30000 || wide.AggregateTokPSec > 50000 {
		t.Errorf("192-MAC aggregate = %v tok/s, want ~39,900", wide.AggregateTokPSec)
	}
	if wide.ChassisW > 1.3*asBuilt.ChassisW {
		t.Errorf("192-MAC chassis %v W is not close to the as-built %v W",
			wide.ChassisW, asBuilt.ChassisW)
	}
	// The aggregate is still compute-bound: the weight-streaming ceiling is
	// above it and the spine's is far above it.
	if wide.AggregateBoundBy != "aggregate compute" {
		t.Errorf("192-MAC bound = %q, want aggregate compute", wide.AggregateBoundBy)
	}
	if wide.MemoryTokPSec < wide.AggregateTokPSec {
		t.Errorf("memory ceiling %v should be above the aggregate %v",
			wide.MemoryTokPSec, wide.AggregateTokPSec)
	}
}

func TestBFMACsAreCheapAndFP64MACsAreNot(t *testing.T) {
	tech := DefaultNodeTech()
	nodes := 512

	bf := 192 * tech.FMABF16PJ * tech.ClockHz * 1e-12 // W per node
	fp64 := 192 * tech.FMAFP64PJ * tech.ClockHz * 1e-12
	refresh := 512 * 2 * tech.RefreshWPerModule // W for the whole chassis

	if bf*float64(nodes) > 0.1*refresh {
		t.Errorf("192 BF16 MACs = %v W, want <=10%% of the %v W floor", bf*float64(nodes), refresh)
	}
	// FP64 MACs are not free either: 192 of them come to 86% of the floor.
	if fp64*float64(nodes) < 0.8*refresh || fp64*float64(nodes) > 0.95*refresh {
		t.Errorf("192 FP64 MACs = %v W, want 80-95%% of the %v W refresh floor",
			fp64*float64(nodes), refresh)
	}
}

func TestGateIsTheSerialBottleneck(t *testing.T) {
	m := DefaultServingModel()
	tech := DefaultNodeTech()
	bf := WgtEncodings()[0]

	// A wide node with a serial gate.
	serial := AnalyzeConfig(m, tech, 512, OptimizeConfig{
		MACs: 192, GateMACs: 1, Batch: 1, Format: bf, DistinctExperts: 8,
	})
	wide := AnalyzeConfig(m, tech, 512, OptimizeConfig{
		MACs: 192, GateMACs: 192, Batch: 1, Format: bf, DistinctExperts: 8,
	})
	if wide.SingleStreamTokPSec <= serial.SingleStreamTokPSec {
		t.Errorf("widening the gate did not help: %v -> %v", serial.SingleStreamTokPSec, wide.SingleStreamTokPSec)
	}
	// It must be free in the FIXED budget. The traffic term legitimately
	// scales, because a wider gate means more tokens/s and so more weight
	// streaming -- that is throughput bought, not overhead added.
	if math.Abs(wide.FixedW-serial.FixedW) > 1e-6 {
		t.Errorf("widening the gate changed the fixed power: %v -> %v W",
			serial.FixedW, wide.FixedW)
	}
	// The gate alone caps the machine: 1 MAC, however wide the node.
	nodeOnly := AnalyzeConfig(m, tech, 512, OptimizeConfig{
		MACs: 4096, GateMACs: 1, Batch: 1, Format: bf, DistinctExperts: 8,
	})
	if nodeOnly.SingleStreamTokPSec >= serial.SingleStreamTokPSec*10 {
		t.Errorf("a 4096-MAC node with a serial gate (%v) is not gate-capped",
			nodeOnly.SingleStreamTokPSec)
	}
}

func TestBatchingNeedsAHotRouter(t *testing.T) {
	m := DefaultServingModel()
	bf := WgtEncodings()[0]

	// The weight traffic per token is D(B) expert-reads / B. Under the
	// no-sharing bound D = min(Experts, TopK*B), so the per-token cost is
	// FLAT until the expert set saturates (B = Experts/TopK = 16) and only
	// then falls as 1/B.
	for _, b := range []int{1, 2, 4, 8, 16} {
		got := m.WeightBytesPerToken(bf, b, m.NoSharingDistinct(b))
		want := m.WeightBytesPerToken(bf, 1, m.NoSharingDistinct(1))
		if math.Abs(got-want)/want > 1e-9 {
			t.Errorf("no-sharing traffic changed at batch %d (D=%d): %v vs %v B/token",
				b, m.NoSharingDistinct(b), got, want)
		}
	}
	// Past saturation it falls as 1/B: at B=32 the whole 128-expert set is
	// read once per 32 tokens, so 4 expert-reads per token against 8.
	got32 := m.WeightBytesPerToken(bf, 32, m.NoSharingDistinct(32))
	want1 := m.WeightBytesPerToken(bf, 1, m.NoSharingDistinct(1))
	if math.Abs(got32-want1/2)/want1 > 1e-9 {
		t.Errorf("past saturation the traffic should halve: %v vs %v B/token", got32, want1)
	}

	// A hot router concentrates the activations, so the distinct set is
	// small and batching pays immediately.
	hot1 := m.WeightBytesPerToken(bf, 1, 8)
	hot32 := m.WeightBytesPerToken(bf, 32, 16)
	if hot32 >= hot1/4 {
		t.Errorf("hot-router traffic did not fall ~4x with batch 32: %v vs %v B/token", hot1, hot32)
	}
}

func TestServingRateIsMinOfThreeCeilings(t *testing.T) {
	m := DefaultServingModel()
	tech := DefaultNodeTech()
	bf := WgtEncodings()[0]
	r := AnalyzeConfig(m, tech, 512, OptimizeConfig{
		MACs: 1, GateMACs: 1, Batch: 1, Format: bf, DistinctExperts: 8,
	})
	if r.ServingTokPSec != r.SingleStreamTokPSec {
		t.Errorf("as built, compute should bind: serving %v, compute %v",
			r.ServingTokPSec, r.SingleStreamTokPSec)
	}
	if r.SingleStreamTokPSec >= r.MemoryTokPSec {
		t.Errorf("compute %v should be below the memory ceiling %v",
			r.SingleStreamTokPSec, r.MemoryTokPSec)
	}
	if r.MemoryTokPSec >= r.FabricTokPSec {
		t.Errorf("memory %v should be below the fabric ceiling %v",
			r.MemoryTokPSec, r.FabricTokPSec)
	}
}

func TestTernaryCutsWeightTraffic(t *testing.T) {
	m := DefaultServingModel()
	enc := WgtEncodings()
	bf := m.WeightBytesPerToken(enc[0], 1, 8)
	tern := m.WeightBytesPerToken(enc[2], 1, 8)
	ratio := bf / tern
	if ratio < 9 || ratio > 11 {
		t.Errorf("ternary/BF16 weight traffic ratio = %.2f, want ~10", ratio)
	}
}

// A node with a second memory type and a wider array is not automatically a
// better node: the extra modules double the capacity-proportional refresh
// floor, and the floor is most of the budget. The mixed node was considered
// (2x LPDDR6 CAMM2 at 192-bit + 2x LPDDR5X LPCAMM2 at 128-bit = a 640-bit
// node) and rejected on two grounds: it needs TWO memory PHY types on the
// node, and it is 1.33x the throughput for 1.8x the power. The reference
// node stays 2x 64 GB 192-bit LPDDR6 CAMM2 (384-bit, ~512 GB/s). This locks
// the pricing in so the comparison stays honest.
func TestMixedMemoryNodeIsWorsePerToken(t *testing.T) {
	m := DefaultServingModel()
	tech := DefaultNodeTech()
	bf := WgtEncodings()[0]

	// A: the reference node -- two 64 GB 192-bit LPDDR6 CAMM2, 384-bit,
	//    ~512 GB/s, 192 MACs.
	a := tech
	a.RefreshWPerModule = 5.0
	a.ModulesPerNode = 2
	a.PerNodeBytesPerSec = 512e9

	// B: the mixed node -- 2x LPDDR6 plus 2x LPDDR5X 64 GB (256 GB/node,
	//    256 MACs). LPDDR5X at 8533 MT/s is 204 GB/s per 128-bit module.
	b := tech
	b.RefreshWPerModule = 5.0
	b.ModulesPerNode = 4
	b.PerNodeBytesPerSec = 920e9

	ra := AnalyzeConfig(m, a, 512, OptimizeConfig{
		MACs: 192, GateMACs: 192, Batch: 1, Format: bf, DistinctExperts: 8})
	rb := AnalyzeConfig(m, b, 512, OptimizeConfig{
		MACs: 256, GateMACs: 192, Batch: 1, Format: bf, DistinctExperts: 8})

	// B is more than a quarter faster...
	if rb.AggregateTokPSec < 1.2*ra.AggregateTokPSec {
		t.Errorf("mixed node should be faster: %v vs %v",
			rb.AggregateTokPSec, ra.AggregateTokPSec)
	}
	// ...but it costs far more than that, so it is worse per token.
	if rb.WPerMTok <= ra.WPerMTok {
		t.Errorf("mixed node should be worse per token: %v vs %v W/Mtok",
			rb.WPerMTok, ra.WPerMTok)
	}
	// The reason is the refresh floor: twice the modules, twice the floor.
	if rb.FixedW < 1.8*ra.FixedW {
		t.Errorf("mixed node fixed power %v W should be ~2x the %v W floor",
			rb.FixedW, ra.FixedW)
	}
}
