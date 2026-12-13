package pnm

// serving.go — Gemma-4 decode traffic and the shipped compute ceiling.
//
// A dispatch is not a 32-byte token id. Expert weights stay in the node's
// DRAM; the hidden state (2816 BF16 = 5632 bytes) has to travel to the expert
// and the result has to travel back. Attention is the same shape, and layers
// are serial. The shipped node (HDL/core/node.v) and the shipped gate
// (HDL/core/moe_gating.v) each issue one MAC and wait out a 3-cycle FMA, so
// a single stream is compute-bound at well under 1 token/s. The old 1.1e6
// tok/s figure divided a spine of tiny flits by 270 and is not a serving rate.

const (
	GemmaHidden   = 2816
	GemmaMoEInter = 704
	GemmaLayers   = 30
	GemmaTopK     = 8
	GemmaExperts  = 128
	GemmaHeads    = 16
	GemmaHeadDim  = 256
	GemmaKVHeads  = 8
	ElemBytesBF16 = 2

	// Issue cycle plus the 3-cycle FMA, not overlapped. See node.v X_GU/X_GUACC.
	ShippedMACs         = 1
	ShippedCyclesPerMAC = 4

	// Paper §2.1 spine: ~128 links × 16 GB/s.
	SpineBytesPerSec = 2e12
	CrossLayerAlpha  = 7.0 / 8.0

	// One-way activation flits per token: each layer sends the hidden state to
	// attention and back, and to each selected expert and back.
	// 30 * 2 * (1+8) = 540. Must match DefaultServingModel().OneWayFlits().
	ActivationFlitsPerToken = 540.0
)

// ServingModel is the reference decode shape. Fields are overridable in tests.
type ServingModel struct {
	Hidden, MoEInter, Layers, TopK, Experts int
	Heads, HeadDim, KVHeads                 int
	MACs, CyclesPerMAC                      int
	GateMACs, GateCyclesPerMAC              int
	ClockHz                                 float64
	SpineBps                                float64
	Alpha                                   float64
}

// DefaultServingModel is the shipped RTL against the Gemma-4 26B-A4B config:
// one MAC per node, one MAC in the gate, 1 GHz projection clock.
func DefaultServingModel() ServingModel {
	return ServingModel{
		Hidden: GemmaHidden, MoEInter: GemmaMoEInter,
		Layers: GemmaLayers, TopK: GemmaTopK, Experts: GemmaExperts,
		Heads: GemmaHeads, HeadDim: GemmaHeadDim, KVHeads: GemmaKVHeads,
		MACs: ShippedMACs, CyclesPerMAC: ShippedCyclesPerMAC,
		GateMACs: 1, GateCyclesPerMAC: ShippedCyclesPerMAC,
		ClockHz: siliconClockHz, SpineBps: SpineBytesPerSec, Alpha: CrossLayerAlpha,
	}
}

// HiddenBytes is the activation tensor that moves. Weights do not.
func (m ServingModel) HiddenBytes() int {
	return m.Hidden * ElemBytesBF16
}

// OneWayFlits counts hidden-state transfers, including the return path.
func (m ServingModel) OneWayFlits() float64 {
	return float64(m.Layers * 2 * (1 + m.TopK))
}

// BytesPerToken is activation traffic plus framing, not a 32-byte header.
func (m ServingModel) BytesPerToken() float64 {
	return m.OneWayFlits() * float64(m.HiddenBytes()+wireFramingBytes)
}

// ExpertCrossBytes is the alpha share of expert round-trips. Attention stays
// on the layer's attention node and does not enter the spine.
func (m ServingModel) ExpertCrossBytes() float64 {
	expertFlits := float64(m.Layers * m.TopK * 2)
	return m.Alpha * expertFlits * float64(m.HiddenBytes()+wireFramingBytes)
}

// SpineTokPerSec is the aggregate cross-layer ceiling, not a single-stream rate.
func (m ServingModel) SpineTokPerSec() float64 {
	b := m.ExpertCrossBytes()
	if b <= 0 || m.SpineBps <= 0 {
		return 0
	}
	return m.SpineBps / b
}

func (m ServingModel) expertMACs() float64 {
	// gate + up + down, weight-stationary matvec.
	return 3 * float64(m.MoEInter) * float64(m.Hidden)
}

func (m ServingModel) attnMACs() float64 {
	q := float64(m.Hidden * m.Heads * m.HeadDim)
	kv := float64(m.Hidden * m.KVHeads * m.HeadDim)
	o := float64(m.Heads * m.HeadDim * m.Hidden)
	return q + 2*kv + o
}

func (m ServingModel) gateMACs() float64 {
	return float64(m.Experts * m.Hidden)
}

func macCycles(macs float64, width, cyc int) float64 {
	if width < 1 {
		width = 1
	}
	if cyc < 1 {
		cyc = 1
	}
	return macs * float64(cyc) / float64(width)
}

// ComputeTokPerSec is one stream. Layers are serial. Top-k experts of a layer
// run in parallel on distinct nodes. Attention and the gate each have their
// own engine and must finish before the next layer starts.
func (m ServingModel) ComputeTokPerSec() float64 {
	layer := macCycles(m.attnMACs(), m.MACs, m.CyclesPerMAC) +
		macCycles(m.expertMACs(), m.MACs, m.CyclesPerMAC) +
		macCycles(m.gateMACs(), m.GateMACs, m.GateCyclesPerMAC)
	token := layer * float64(m.Layers)
	if token <= 0 || m.ClockHz <= 0 {
		return 0
	}
	return m.ClockHz / token
}

// FP64TFLOPS is 2 FLOPs per FMA times the MACs that actually exist.
// 197 TFLOPS required 192 FP64 FMAs per node; the RTL instantiates one.
func (m ServingModel) FP64TFLOPS(nodes int) float64 {
	macs := m.MACs
	if macs < 1 {
		macs = 1
	}
	return float64(nodes*macs) * 2 * m.ClockHz / 1e12
}

// CeilingTokPerSec is the binding single-chassis rate: min(spine, compute).
// Memory bandwidth is applied by the DRAM analyzer on top of this.
func (m ServingModel) CeilingTokPerSec() (float64, string) {
	spine := m.SpineTokPerSec()
	compute := m.ComputeTokPerSec()
	if compute <= 0 {
		return spine, "spine"
	}
	if spine <= 0 || compute < spine {
		return compute, "shipped compute (1 MAC/node, issue-then-wait FMA)"
	}
	return spine, "spine"
}
