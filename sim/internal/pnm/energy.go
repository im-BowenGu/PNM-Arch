package pnm

// energy.go — the node-network energy model and the per-node multi-channel
// memory model.
//
// Two coupled questions the paper's architecture raises:
//
//  1. Multi-channel memory.  Every compute node is paired with two 64 GB
//     192-bit CAMM2/LPDDR6 modules (128 GB total, the reference packaging).
//     Each module is eight 24-bit LPDDR6 channels = sixteen 12-bit
//     sub-channels, so a node is sixteen channels / thirty-two sub-channels at
//     ~512 GB/s.  Word-interleaving the subsystem across C channels multiplies
//     the node's (hence the request's) memory bandwidth by C while leaving the
//     per-channel read latency unchanged (HDL/core/node_mem.v; node.v ingest
//     width MEM_CHAN).  MemoryChannelRows quantify the scaling.
//
//  2. Node-network energy.  A flit crosses the NoB/spine through flit_gate /
//     xy_turn / lxy_repeater / vc_merge repeater cells.  The network energy per
//     token is (dispatches/token) x (mean NoB hops) x (per-hop repeater
//     energy), which scales with chassising but not with the payload-dependent
//     link model.  NodeNetworkEnergy adds it to node/router/spine/PSU power to
//     give total chassis power and the network's share of it.
//
// Every figure is a characterized model input (the repo's power_rails.v cell
// budget or a paper parameter), clearly labelled; none is a silicon
// measurement.

import (
	"fmt"
	"strings"
)

// EnergyParams bundles the power/energy model inputs.
//
// These are the same physical inputs as optimize.go's NodeTech, kept in the
// older per-dispatch shape so the node/network budget table and the
// design-space sweep cannot disagree.
type EnergyParams struct {
	// Repeater energy per cycle a link is active (pJ).
	RepeaterPJPerHop float64
	// SerDes energy per byte per hop (pJ).
	SerdesPJPerByteHop float64
	// DRAM energy per byte over the full path (pJ).
	DRAMPJPerByte float64

	// Node rail budgets (W).
	//   NodeIdleW: the capacity-proportional floor -- DRAM refresh plus
	//              leakage. It does not fall when the node is idle.
	//   NodeMacW:  the MAC array at full occupancy, MACs x per-FMA energy.
	//   NodeDramW: DRAM read energy, charged per byte on the traffic term.
	NodeIdleW float64
	NodeMacW  float64
	NodeDramW float64
	// WeightBytesPerToken is the DRAM traffic one token's weight streaming
	// costs. It is the dominant traffic term: 2.9 GB against 3 MB of
	// activation.
	WeightBytesPerToken float64
	ClockHz             float64

	// Shared chassis infrastructure (W).
	RouterW float64
	SpineW  float64

	// Power-supply / thermal efficiency (0..1). Raw rail power is divided by
	// this to get wall power.
	PsuEfficiency float64
}

// pjAtClock is watts for a per-cycle energy at hz. 1 pJ/cycle at 1 GHz is 1 mW.
func pjAtClock(pj, hz float64) float64 {
	return pj * hz / 1e12
}

// DefaultEnergyParams is the physical model: DRAM refresh and leakage as the
// node's fixed floor, the MAC array at the specified 192 MACs, and the
// traffic terms charged per byte.
//
// The previous version of this model used the placeholder pJ constants in
// power_rails.v, which described a per-cycle energy that the 1 GHz clock then
// multiplied by ten; the node came out at 138 W for a single FMA and two DRAM
// modules, which is not a number any circuit produces. See optimize.go.
func DefaultEnergyParams() EnergyParams {
	t := DefaultNodeTech()
	s := DefaultServingModel()
	bf := WgtEncodings()[0]
	// The specified node: 192 FP64 MACs.
	const macs = 192
	return EnergyParams{
		RepeaterPJPerHop:    t.LinkPJPerBit * 16, // a 128-bit link, per bit
		SerdesPJPerByteHop:  t.LinkPJPerBit / 8,
		DRAMPJPerByte:       t.DRAMPJPerByte,
		NodeIdleW:           t.ModulesPerNode*t.RefreshWPerModule + t.NodeLeakageW + t.FabricIdleW,
		NodeMacW:            pjAtClock(macs*t.FMAFP64PJ, t.ClockHz),
		NodeDramW:           0, // charged per byte on the traffic term
		WeightBytesPerToken: s.WeightBytesPerToken(bf, 1, s.NoSharingDistinct(1)),
		ClockHz:             t.ClockHz,
		RouterW:             t.RouterW,
		SpineW:              t.SpineW,
		PsuEfficiency:       0.92,
	}
}

// meanAbsDiff is E|X-Y| for X,Y uniform on {0..n-1}: (n^2-1)/(3n).  It is the
// expected dimension-order hop count along one axis of an n-node extent.
func meanAbsDiff(n int) float64 {
	if n <= 1 {
		return 0
	}
	return float64(n*n-1) / (3 * float64(n))
}

// AvgNoBHops is the expected number of NoB/spine repeater hops a uniformly
// addressed flit traverses in the chassis: the spine descends to the target
// layer, then dimension-order X/Y crosses that board.
func AvgNoBHops(dims Dims) float64 {
	return meanAbsDiff(dims.Layers) + meanAbsDiff(dims.Bx) + meanAbsDiff(dims.By)
}

// EnergyAnalysis is the node-network energy budget at one token rate.
type EnergyAnalysis struct {
	Dims             Dims    `json:"dims"`
	Nodes            int     `json:"nodes"`
	TokPSec          float64 `json:"tok_per_sec"`
	AvgHops          float64 `json:"avg_hops"`
	DispatchesPerSec float64 `json:"dispatches_per_sec"`
	FlitBytes        int     `json:"flit_bytes"`

	NetworkW   float64 `json:"network_w"` // repeater + SerDes dynamic power
	NodeW      float64 `json:"node_w"`    // nodes x (idle+mac+dram)
	InfraW     float64 `json:"infra_w"`   // router + spine
	WallW      float64 `json:"wall_w"`    // (node+infra+network)/PSU, incl. thermal margin
	EnergyPJ   float64 `json:"energy_pj_per_token"`
	NetworkPct float64 `json:"network_pct"` // network share of raw rail power
}

// AnalyzeNodeNetworkEnergy computes the network/node/infra power and the
// energy per token for one chassis at a given token rate.
func AnalyzeNodeNetworkEnergy(dims Dims, tokPSec float64, payloadBytes int, p EnergyParams) EnergyAnalysis {
	nodes := dims.Layers * dims.Bx * dims.By
	hops := AvgNoBHops(dims)
	dispatches := tokPSec * DispatchesPerToken
	flitBytes := payloadBytes + wireFramingBytes

	// LINK_PJ is per active cycle. A flit occupies the link for
	// ceil(bytes / 16) cycles at the 128-bit projection, on every hop.
	bpc := int(siliconBytesPerCycle)
	linkCycles := 1
	if bpc > 0 && flitBytes > bpc {
		linkCycles = (flitBytes + bpc - 1) / bpc
	}
	energyPerDispatchPJ := hops * (float64(linkCycles)*p.RepeaterPJPerHop + float64(flitBytes)*p.SerdesPJPerByteHop)
	networkW := dispatches * energyPerDispatchPJ / 1e12

	// The dominant traffic term is not the fabric: it is the weight
	// streaming, 2.9 GB per token against 3 MB of activation. It is charged
	// here so the node/network table and the design-space sweep agree.
	weightPJ := p.WeightBytesPerToken * p.DRAMPJPerByte
	dramTrafficW := tokPSec * weightPJ / 1e12

	nodeW := float64(nodes) * (p.NodeIdleW + p.NodeMacW + p.NodeDramW)
	infraW := p.RouterW + p.SpineW
	rawW := nodeW + infraW + networkW + dramTrafficW
	wallW := rawW / p.PsuEfficiency

	netPct := 0.0
	if rawW > 0 {
		netPct = 100 * networkW / rawW
	}
	return EnergyAnalysis{
		Dims:             dims,
		Nodes:            nodes,
		TokPSec:          tokPSec,
		AvgHops:          hops,
		DispatchesPerSec: dispatches,
		FlitBytes:        flitBytes,
		NetworkW:         networkW,
		NodeW:            nodeW,
		InfraW:           infraW,
		WallW:            wallW,
		EnergyPJ:         wallW / tokPSec * 1e12,
		NetworkPct:       netPct,
	}
}

// AnalyzeSweepEnergy evaluates the node-network energy budget for every
// distinct chassis shape in a sweep, all at the same analytic token rate.
//
// The rate is the ACHIEVABLE one -- min(spine, memory, shipped compute) --
// not the spine ceiling. The spine ceiling is unreachable: the shipped
// datapath computes at 0.2 tok/s, so evaluating the traffic terms there would
// describe a machine that does not exist. At the achievable rate the traffic
// terms are small and the node's refresh floor dominates, which is the
// operating point the paper quotes.
func AnalyzeSweepEnergy(pts []BenchmarkPoint, ref ReferenceParams, p EnergyParams) []EnergyAnalysis {
	seen := map[Dims]bool{}
	var out []EnergyAnalysis
	rate := ref.ComputeTokPSec
	if rate <= 0 {
		rate = ref.FabricTokPSec
	}
	for _, pt := range pts {
		if seen[pt.Dims] {
			continue
		}
		seen[pt.Dims] = true
		out = append(out, AnalyzeNodeNetworkEnergy(pt.Dims, rate, ref.PayloadBytes, p))
	}
	return out
}

// MemChannelRow is one row of the per-node multi-channel memory scaling table.
type MemChannelRow struct {
	Channels       int     `json:"channels"`         // sub-channels
	Modules        int     `json:"modules"`          // 64 GB 192-bit modules (channels/16)
	PerChannelGBps float64 `json:"per_channel_gbps"` // 12-bit sub-channel rate
	NodeGBps       float64 `json:"node_gbps"`
	ChassisTBps    float64 `json:"chassis_tbps"`
	BytesPerBeat   int     `json:"bytes_per_beat"`
	Reference      bool    `json:"reference"` // the 128 GB dual-module config
	Note           string  `json:"note"`
}

// AnalyzeMemoryChannels scales one node's memory bandwidth with the channel
// count.  Per-channel bandwidth is unchanged; node bandwidth is
// PerChannelGBps x channels and the whole-chassis aggregate multiplies by the
// node count.  BytesPerBeat is the node_mem.v egress width in bytes (CHANNELS x
// element width) that node.v ingests per clock.  Modules = channels divided by
// the 16 sub-channels of one 64 GB 192-bit module.
func AnalyzeMemoryChannels(perChannelGBps float64, nodeCount int, elemBytes int, channels []int) []MemChannelRow {
	rows := make([]MemChannelRow, 0, len(channels))
	for _, c := range channels {
		node := perChannelGBps * float64(c)
		modules := c / SubChannelsPerModule
		note := fmt.Sprintf("node_mem %d-channel interleave", c)
		if modules == ReferenceModules {
			note += " (reference: 2x64 GB 192-bit CAMM2)"
		}
		rows = append(rows, MemChannelRow{
			Channels:       c,
			Modules:        modules,
			PerChannelGBps: perChannelGBps,
			NodeGBps:       node,
			ChassisTBps:    node * float64(nodeCount) / 1000,
			BytesPerBeat:   c * elemBytes,
			Reference:      modules == ReferenceModules,
			Note:           note,
		})
	}
	return rows
}

// DefaultMemChannelCounts is the channel sweep (paper §2.16 sub-channels):
// 16 = one 64 GB module, 32 = the two-module reference node, and two wider
// points for headroom.  The reference node is 32 sub-channels = ~512 GB/s.
func DefaultMemChannelCounts() []int {
	return []int{SubChannelsPerModule, 2 * SubChannelsPerModule, 4 * SubChannelsPerModule}
}

// PerNodeChannelGBps is the LPDDR6 reference divided across the paper's 16
// per-module sub-channels: the per-channel rate the multi-channel model scales
// from (256 GB/s / 16 = 16 GB/s per 12-bit sub-channel).
const PerNodeChannelGBps = 256.0 / 16.0 // 16 GB/s/sub-channel

// One 64 GB 192-bit CAMM2/LPDDR6 module is eight 24-bit channels = sixteen
// 12-bit sub-channels.  The reference node pairs two of them (128 GB, 384-bit,
// ~512 GB/s), so ReferenceModules = 2 and the node carries 32 sub-channels.
const (
	SubChannelsPerModule = 16
	ReferenceModules     = 2
)

// RenderEnergy prints the node-network energy and multi-channel memory tables.
func (r *BenchmarkReport) RenderEnergy() string {
	var sb strings.Builder
	sb.WriteString("\n=== Node-network energy estimate (characterized model inputs, none measured) ===\n")
	sb.WriteString(fmt.Sprintf("%-14s %-6s %-8s %-11s %-12s %-12s %-11s %-11s %-10s\n",
		"chassis", "nodes", "hops", "tok/s", "network W", "node W", "infra W", "wall W", "net %"))
	for _, e := range r.Energy {
		sb.WriteString(fmt.Sprintf("%-14s %-6d %-8.2f %-11.0f %-12.3f %-12.1f %-11.1f %-11.1f %-10.2f\n",
			e.Dims.String(), e.Nodes, e.AvgHops, e.TokPSec, e.NetworkW, e.NodeW,
			e.InfraW, e.WallW, e.NetworkPct))
	}
	sb.WriteString("  network = activation flits/token x hops x (link cycles x repeater + SerDes);\n")
	sb.WriteString("  hops = E|layer diff| + E|dx| + E|dy| (dimension-order spine + X/Y);\n")
	sb.WriteString("  node = nodes x (DRAM refresh + leakage + the 192-MAC array at full\n")
	sb.WriteString("  occupancy) from the physical energy model; the refresh term is 52% of the fully-busy chassis (93% at idle);\n")
	sb.WriteString("  the dominant TRAFFIC term is the weight streaming (2.9 GB/token), not the\n")
	sb.WriteString("  fabric; wall = (node+infra+network+DRAM traffic)/0.92 (PSU).\n")

	sb.WriteString("\n=== Per-node multi-channel memory (node_mem.v interleave, model inputs) ===\n")
	sb.WriteString(fmt.Sprintf("%-9s %-8s %-12s %-12s %-12s %-13s %s\n",
		"channels", "modules", "per-chan", "node BW", "chassis BW", "bytes/beat", "note"))
	sb.WriteString(fmt.Sprintf("%-9s %-8s %-12s %-12s %-12s %-13s %s\n",
		"", "(64GB)", "(GB/s)", "(GB/s)", "(TB/s)", "", ""))
	for _, m := range r.MemoryChannels {
		sb.WriteString(fmt.Sprintf("%-9d %-8d %-12.1f %-12.1f %-12.2f %-13d %s\n",
			m.Channels, m.Modules, m.PerChannelGBps, m.NodeGBps, m.ChassisTBps, m.BytesPerBeat, m.Note))
	}
	sb.WriteString("  node BW = per-channel x channels; bytes/beat = channels x element width;\n")
	sb.WriteString("  one 64 GB 192-bit CAMM2 module = 16 sub-channels; reference node = 2 modules\n")
	sb.WriteString("  (128 GB, 384-bit, ~512 GB/s) = 32 sub-channels.\n")
	sb.WriteString("  (node.v MEM_CHAN ingest); per-channel latency is unchanged by interleaving.\n")
	return sb.String()
}
