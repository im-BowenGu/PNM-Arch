package pnm

import (
	"fmt"
	"strings"
)

// optimize.go — a physically grounded power/throughput model, and the
// optimization sweep over the knobs that actually exist.
//
// The previous power model (energy.go) charged a node for its MAC array, its
// DRAM and its link in per-cycle pJ, with constants that were never tied to a
// circuit. That made three things impossible to answer: what a node costs as
// built versus as specified, whether the MAC array or the DRAM is the power
// problem, and whether adding compute is worth the watts.
//
// This model is built the way the physics is:
//
//   - DRAM energy is per BYTE moved (array + PHY + controller), not per cycle.
//     The node's 64 GB modules also burn a refresh floor that is proportional
//     to capacity and independent of traffic -- that floor is the machine's
//     irreducible power.
//   - MAC energy is per FMA, times the number of MACs, times the precision.
//     A 53x53 FP64 multiplier is ~45 pJ; a BF16 one is ~3 pJ. This is the
//     knob the throughput argument turns.
//   - Link energy is per BIT per hop (SerDes + repeater).
//
// Everything here is a characterized model input, not a measurement of this
// design. The point is that the trade-offs become legible.

// NodeTech holds the energy constants of a mature-node (28 nm DUV) node at
// the 1 GHz projection clock. One significant figure each; see the comment.
type NodeTech struct {
	// FMA energy per multiply-accumulate, per format.
	FMAFP64PJ float64
	FMAFP32PJ float64
	FMABF16PJ float64
	FMAINT8PJ float64
	FMATernPJ float64 // select-add (BitNet b1.58): no multiplier

	// DRAM energy over the full path (array + PHY + controller), per byte.
	DRAMPJPerByte float64
	// Link energy per bit per hop (SerDes + repeater).
	LinkPJPerBit float64
	// Refresh floor per 64 GB module, independent of traffic. This is the
	// manuscript's own per-module figure: a 64 GB 192-bit LPDDR6 CAMM2 module
	// has a thermal envelope of ~5 W, and the reference node carries TWO of
	// them, so the node's DRAM floor is ~10 W. (The pre-correction 15 W/node
	// budget counted one module's 5 W on a two-module node.)
	RefreshWPerModule float64
	// Static leakage of the node's own logic, and of the fabric repeater
	// sitting next to it.
	NodeLeakageW float64
	FabricIdleW  float64
	// Modules per node and the chassis infrastructure.
	ModulesPerNode float64
	// PerNodeBytesPerSec is the node's own memory bandwidth, used for the
	// aggregate DRAM ceiling. The reference node is 512 GB/s (two 64 GB
	// 192-bit LPDDR6 modules at 10.7 Gb/s/pin, 384-bit).
	PerNodeBytesPerSec float64
	RouterW            float64
	SpineW             float64
	ClockHz            float64
}

// DefaultNodeTech is the reference node: 28 nm DUV, two 64 GB 192-bit
// LPDDR6 CAMM2 modules, 1 GHz.
func DefaultNodeTech() NodeTech {
	return NodeTech{
		FMAFP64PJ:          45.0, // 53x53 multiplier + 53-bit adder
		FMAFP32PJ:          8.0,  // 24x24 multiplier + adder
		FMABF16PJ:          3.0,  // 11x11 multiplier + adder
		FMAINT8PJ:          0.6,  // 8x8 multiplier
		FMATernPJ:          0.15, // select-add, no multiplier
		DRAMPJPerByte:      10.0, // array + PHY + controller, ~10 pJ/bit
		LinkPJPerBit:       1.2,  // SerDes + repeater hop
		RefreshWPerModule:  5.0,  // 64 GB LPDDR6 CAMM2 module
		NodeLeakageW:       0.5,
		FabricIdleW:        0.2,
		ModulesPerNode:     2,
		PerNodeBytesPerSec: 512e9,
		RouterW:            10.0,
		SpineW:             72.0,
		ClockHz:            1e9,
	}
}

// WgtEncoding is a weight encoding and the cost of computing with it.
type WgtEncoding struct {
	Name        string
	BytesPerWgt float64
	FMAPJ       float64
}

// WgtEncodings are the encodings the node can execute.
func WgtEncodings() []WgtEncoding {
	t := DefaultNodeTech()
	return []WgtEncoding{
		{"BF16", 2.0, t.FMABF16PJ},
		{"INT8", 1.0, t.FMAINT8PJ},
		{"Ternary (1.58b)", 1.58 / 8.0, t.FMATernPJ},
	}
}

// OptimizeConfig is one point in the design space.
type OptimizeConfig struct {
	MACs int // MAC array width per node
	// GateMACs is the width of the MoE gate. The gate is a serial dot
	// product (hidden x router_weights); left at one MAC it caps the whole
	// machine no matter how wide the compute nodes are.
	GateMACs int
	Batch    int // tokens per weight-stationary pass
	Format   WgtEncoding
	// DistinctExperts is how many distinct experts a batch touches. The
	// no-sharing bound is min(Experts, TopK*Batch); a hot router does much
	// better, and this is the number an activation histogram supplies.
	DistinctExperts int
}

// OptimizeResult is the outcome of one configuration.
type OptimizeResult struct {
	MACs              int     `json:"macs"` // MAC array width; the memory bus is fixed at 384-bit
	GateMACs          int     `json:"gate_macs"`
	Batch             int     `json:"batch"`
	Format            string  `json:"format"`
	DistinctExperts   int     `json:"distinct_experts"`
	WeightBytesPerTok float64 `json:"weight_bytes_per_token"`
	ActBytesPerTok    float64 `json:"act_bytes_per_token"`

	// SingleStreamTokPSec is one request, alone: layers are serial, the
	// gate is serial, and the experts of a layer run in parallel but the
	// next layer waits. This is a LATENCY number (1/rate), not the machine's
	// throughput.
	SingleStreamTokPSec float64 `json:"single_stream_tok_sec"`

	// AggregateTokPSec is what the chassis sustains with enough concurrent
	// requests: the 512 nodes and the per-layer gates are independent, so the
	// aggregate is set by the TOTAL MAC capacity, the TOTAL DRAM bandwidth
	// and the spine, not by any one request's serial chain.
	AggregateTokPSec  float64 `json:"aggregate_tok_sec"`
	AggregateBoundBy  string  `json:"aggregate_bound_by"`
	StreamsToSaturate float64 `json:"streams_to_saturate"`

	MemoryTokPSec    float64 `json:"memory_tok_sec"`
	FabricTokPSec    float64 `json:"fabric_tok_sec"`
	ServingTokPSec   float64 `json:"serving_tok_sec"`
	BoundBy          string  `json:"bound_by"`
	FixedW           float64 `json:"fixed_w"`
	TrafficW         float64 `json:"traffic_w"`
	ChassisW         float64 `json:"chassis_w"`
	EnergyPerTokenPJ float64 `json:"energy_per_token_pj"`
	WPerMTok         float64 `json:"w_per_mtok"`
}

// ExpertBytes is one expert's weight footprint at the given encoding.
func (m ServingModel) ExpertBytes(f WgtEncoding) float64 {
	return float64((2*m.MoEInter*m.Hidden + m.Hidden*m.MoEInter)) * f.BytesPerWgt
}

// WeightBytesPerToken is the DRAM traffic a token costs: the distinct
// experts its batch touched, read once, amortized over the batch.
func (m ServingModel) WeightBytesPerToken(f WgtEncoding, batch, distinct int) float64 {
	if batch < 1 {
		batch = 1
	}
	if distinct < 1 {
		distinct = 1
	}
	return float64(distinct) * m.ExpertBytes(f) * float64(m.Layers) / float64(batch)
}

// NoSharingDistinct is the worst case: every token activates its own
// experts, so the distinct set saturates at the expert count.
func (m ServingModel) NoSharingDistinct(batch int) int {
	d := m.TopK * batch
	if d > m.Experts {
		d = m.Experts
	}
	if d < 1 {
		d = 1
	}
	return d
}

// MACsPerToken is the arithmetic a token costs.
func (m ServingModel) MACsPerToken() float64 {
	perLayer := m.expertMACs()*float64(m.TopK) + m.attnMACs() + m.gateMACs()
	return perLayer * float64(m.Layers)
}

// AnalyzeConfig computes the throughput and power of one configuration.
//
// The three ceilings are independent: compute (the node's MACs and the
// gate's), memory (the DRAM traffic a token's weight streaming costs), and
// fabric (the activation traffic that crosses the spine). The serving rate
// is the minimum. The power is the fixed refresh/leakage floor plus the
// traffic energy at that rate -- which is the whole point: the floor does
// not shrink when the machine is idle, so throughput that does not cost
// power is free.
func AnalyzeConfig(m ServingModel, t NodeTech, nodes int, cfg OptimizeConfig) OptimizeResult {
	macs := cfg.MACs
	if macs < 1 {
		macs = 1
	}
	gateMACs := cfg.GateMACs
	if gateMACs < 1 {
		gateMACs = 1
	}
	batch := cfg.Batch
	if batch < 1 {
		batch = 1
	}

	res := OptimizeResult{
		MACs:            macs,
		GateMACs:        gateMACs,
		Batch:           batch,
		Format:          cfg.Format.Name,
		DistinctExperts: cfg.DistinctExperts,
	}

	res.WeightBytesPerTok = m.WeightBytesPerToken(cfg.Format, batch, cfg.DistinctExperts)
	res.ActBytesPerTok = m.BytesPerToken()

	// -- compute, single stream: the node's MACs scale the engines ---
	sm := m
	sm.MACs = macs
	sm.GateMACs = gateMACs
	res.SingleStreamTokPSec = sm.ComputeTokPerSec()

	// -- aggregate compute: the nodes and the gates are independent ---------
	// The node pool supplies the expert and attention work; the per-layer
	// gates supply the router work. Each has its own capacity, and the
	// aggregate rate is the smaller of the two.
	gateWork := m.gateMACs() * float64(m.Layers)
	nodeMACs := m.MACsPerToken() - gateWork
	nodeCap := float64(nodes) * float64(macs) * t.ClockHz
	gateCap := float64(m.Layers) * float64(gateMACs) * t.ClockHz
	aggCompute := 0.0
	if nodeMACs > 0 && nodeCap > 0 {
		aggCompute = nodeCap / nodeMACs
	}
	if gateWork > 0 && gateCap > 0 {
		if g := gateCap / gateWork; aggCompute == 0 || g < aggCompute {
			aggCompute = g
		}
	}

	// -- memory: the aggregate DRAM bus against the weight traffic ---------
	aggBytesPerSec := float64(nodes) * t.PerNodeBytesPerSec
	if res.WeightBytesPerTok > 0 {
		res.MemoryTokPSec = aggBytesPerSec / res.WeightBytesPerTok
	}

	// -- fabric: the activation traffic that actually crosses the spine ----
	crossBytes := m.ExpertCrossBytes()
	if crossBytes > 0 {
		res.FabricTokPSec = m.SpineBps / crossBytes
	}

	// -- the aggregate rate is the smallest ceiling ------------------------
	res.AggregateTokPSec = aggCompute
	res.AggregateBoundBy = "aggregate compute"
	if res.MemoryTokPSec > 0 && res.MemoryTokPSec < res.AggregateTokPSec {
		res.AggregateTokPSec = res.MemoryTokPSec
		res.AggregateBoundBy = "memory (weight streaming)"
	}
	if res.FabricTokPSec > 0 && res.FabricTokPSec < res.AggregateTokPSec {
		res.AggregateTokPSec = res.FabricTokPSec
		res.AggregateBoundBy = "fabric (activation)"
	}
	// How many concurrent requests it takes to reach the aggregate rate.
	if res.SingleStreamTokPSec > 0 {
		res.StreamsToSaturate = res.AggregateTokPSec / res.SingleStreamTokPSec
	}

	// -- the single-stream serving rate is the smallest ceiling -----------
	res.ServingTokPSec = res.SingleStreamTokPSec
	res.BoundBy = "compute (single stream)"
	if res.MemoryTokPSec > 0 && res.MemoryTokPSec < res.ServingTokPSec {
		res.ServingTokPSec = res.MemoryTokPSec
		res.BoundBy = "memory (weight streaming)"
	}
	if res.FabricTokPSec > 0 && res.FabricTokPSec < res.ServingTokPSec {
		res.ServingTokPSec = res.FabricTokPSec
		res.BoundBy = "fabric (activation)"
	}

	// -- power -------------------------------------------------------------
	// Fixed: the DRAM refresh floor plus leakage, per node, whether or not
	// the node is doing anything. This is the machine's irreducible draw.
	res.FixedW = float64(nodes) * (t.ModulesPerNode*t.RefreshWPerModule +
		t.NodeLeakageW + t.FabricIdleW)

	// Traffic energy per token, in pJ:
	//   weights    -> DRAM, the dominant term
	//   activation -> the fabric, over the average hop count
	//   arithmetic -> the MACs
	hops := AvgNoBHops(Dims{Layers: m.Layers, Bx: 8, By: 8})
	weightPJ := res.WeightBytesPerTok * t.DRAMPJPerByte
	actPJ := res.ActBytesPerTok * (hops * t.LinkPJPerBit / 8)
	macPJ := m.MACsPerToken() * cfg.Format.FMAPJ
	res.EnergyPerTokenPJ = weightPJ + actPJ + macPJ

	res.TrafficW = res.AggregateTokPSec * res.EnergyPerTokenPJ / 1e12
	res.ChassisW = res.FixedW + res.TrafficW + t.RouterW + t.SpineW

	if res.AggregateTokPSec > 0 {
		res.WPerMTok = res.ChassisW / (res.AggregateTokPSec / 1e6)
	}
	return res
}

// OptimizeSweep evaluates the design space: node MAC count x gate MAC count
// count x batch x precision, under the no-sharing expert bound and under a
// hot-router bound.
//
// The no-sharing bound (every token activates its own experts) is the
// pessimistic end; a real router concentrates on hot experts, and
// DistinctExperts is the number an activation histogram supplies.
func OptimizeSweep(m ServingModel, t NodeTech, nodes int) []OptimizeResult {
	var out []OptimizeResult
	for _, macs := range []int{1, 16, 64, 192, 512, 4096} {
		for _, gate := range []int{1, 64, 192} {
			for _, batch := range []int{1, 8, 32} {
				for _, f := range WgtEncodings() {
					noShare := m.NoSharingDistinct(batch)
					out = append(out, AnalyzeConfig(m, t, nodes, OptimizeConfig{
						MACs: macs, GateMACs: gate, Batch: batch, Format: f,
						DistinctExperts: noShare,
					}))
					hot := 16
					if noShare < hot {
						hot = noShare
					}
					if hot == noShare {
						continue // the two bounds coincide
					}
					out = append(out, AnalyzeConfig(m, t, nodes, OptimizeConfig{
						MACs: macs, GateMACs: gate, Batch: batch, Format: f,
						DistinctExperts: hot,
					}))
				}
			}
		}
	}
	return out
}

// DistinctExpertsForMemoryBound is the number of distinct experts above which
// the weight streaming, not the compute, becomes the ceiling. Below it,
// compute binds.
func DistinctExpertsForMemoryBound(m ServingModel, t NodeTech, nodes int, cfg OptimizeConfig, computeTokPSec float64) int {
	expertBytes := m.ExpertBytes(cfg.Format)
	if expertBytes <= 0 || computeTokPSec <= 0 {
		return 0
	}
	aggBytesPerSec := float64(nodes) * t.PerNodeBytesPerSec
	d := aggBytesPerSec / (expertBytes * float64(m.Layers) * float64(cfg.Batch) * computeTokPSec)
	return int(d) + 1
}

// RenderOptimize prints the sweep as a table.
func RenderOptimize(rows []OptimizeResult) string {
	var sb strings.Builder
	sb.WriteString("\n=== Power / throughput sweep (model inputs, none measured) ===\n")
	sb.WriteString("  node memory is fixed at 2x 192-bit CAMM2 = 384-bit (512 GB/s) for every\n")
	sb.WriteString("  row; \"MAC ln\" and \"gate\" are the ARRAY widths -- a separate knob, and\n")
	sb.WriteString("  192 BF16 MACs consume exactly one 384-bit bus beat (192 x 2 B).\n")
	sb.WriteString(fmt.Sprintf("%-6s %-6s %-20s %-6s %-6s %-12s %-12s %-12s %-10s %-22s %-9s %-9s\n",
		"MAC ln", "gate", "format", "D", "batch", "1 stream", "aggregate", "memory",
		"streams", "aggregate bound by", "chassis W", "W/Mtok"))
	for _, r := range rows {
		sb.WriteString(fmt.Sprintf("%-6d %-6d %-20s %-6d %-6d %-12.4g %-12.4g %-12.4g %-10.0f %-22s %-9.0f %-9.4g\n",
			r.MACs, r.GateMACs, r.Format, r.DistinctExperts, r.Batch,
			r.SingleStreamTokPSec, r.AggregateTokPSec, r.MemoryTokPSec,
			r.StreamsToSaturate, r.AggregateBoundBy, r.ChassisW, r.WPerMTok))
	}
	return sb.String()
}
