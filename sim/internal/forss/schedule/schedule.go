package schedule

import (
	"errors"
	"fmt"
	"sort"
)

const Schema = "forss.reconfiguration-schedule/v0"

// Label marks planning values as non-measured.
type Label string

const (
	LabelDerived   Label = "derived"
	LabelTarget    Label = "target"
	LabelProjected Label = "projected"
)

func (l Label) valid() bool {
	switch l {
	case LabelDerived, LabelTarget, LabelProjected:
		return true
	default:
		return false
	}
}

type PersonalityRef struct {
	Personality string `json:"personality"`
	Version     string `json:"version"`
}

type Node struct {
	ID                 string         `json:"node"`
	Class              string         `json:"class"`
	AvailableFromMS    int64          `json:"available_from_ms"`
	AvailableUntilMS   int64          `json:"available_until_ms"`
	CurrentPersonality PersonalityRef `json:"current_personality"`
}

type SwapRequest struct {
	Node         string         `json:"node"`
	To           PersonalityRef `json:"to_personality"`
	Reason       string         `json:"reason"`
	DeadlineMS   *int64         `json:"deadline_ms,omitempty"`
	RequestOrder int            `json:"-"`
}

type CostModel struct {
	Selector   CostSelector `json:"selector"`
	QuiesceMS  int64        `json:"quiesce_ms"`
	DrainMS    int64        `json:"drain_ms"`
	LoadMS     int64        `json:"load_ms"`
	VerifyMS   int64        `json:"verify_ms"`
	ActivateMS int64        `json:"activate_ms"`
	ResumeMS   int64        `json:"resume_ms"`
	Label      Label        `json:"label"`
}

type CostSelector struct {
	Class string `json:"class,omitempty"`
	Node  string `json:"node,omitempty"`
}

type WorkloadWindow struct {
	Node    string `json:"node"`
	StartMS int64  `json:"start_ms"`
	EndMS   int64  `json:"end_ms"`
	Name    string `json:"name,omitempty"`
}

type Input struct {
	Nodes           []Node           `json:"-"`
	Requests        []SwapRequest    `json:"-"`
	CostModels      []CostModel      `json:"-"`
	WorkloadWindows []WorkloadWindow `json:"-"`
	Label           Label            `json:"-"`
}

type Window struct {
	StartMS int64 `json:"start_ms"`
	EndMS   int64 `json:"end_ms"`
}

type Windows struct {
	Quiesce  Window `json:"quiesce"`
	Drain    Window `json:"drain"`
	Load     Window `json:"load"`
	Verify   Window `json:"verify"`
	Activate Window `json:"activate"`
	Resume   Window `json:"resume"`
}

type RollbackWindows struct {
	Load     Window `json:"load"`
	Verify   Window `json:"verify"`
	Activate Window `json:"activate"`
	Resume   Window `json:"resume"`
}

type Rollback struct {
	On      string          `json:"on"`
	Windows RollbackWindows `json:"windows"`
}

type EntryMetrics struct {
	SwapTotalMS  int64 `json:"swap_total_ms"`
	UnroutableMS int64 `json:"unroutable_ms"`
	Label        Label `json:"label"`
}

type Entry struct {
	Index      int            `json:"index"`
	Node       string         `json:"node"`
	From       PersonalityRef `json:"from"`
	To         PersonalityRef `json:"to"`
	Reason     string         `json:"reason"`
	Windows    Windows        `json:"windows"`
	Unroutable Window         `json:"unroutable"`
	Rollback   Rollback       `json:"rollback"`
	Metrics    EntryMetrics   `json:"metrics"`
}

type Invariants struct {
	NoDispatchToDrainingOrLoadingNode bool `json:"no_dispatch_to_draining_or_loading_node"`
	OneInflightSwapPerNode            bool `json:"one_inflight_swap_per_node"`
	RollbackOnVerifyFailure           bool `json:"rollback_on_verify_failure"`
	DeterministicOrdering             bool `json:"deterministic_ordering"`
}

type Metrics struct {
	SwapCount             int   `json:"swap_count"`
	MaxUnroutableMS       int64 `json:"max_unroutable_ms"`
	TotalUnroutableNodeMS int64 `json:"total_unroutable_node_ms"`
	Label                 Label `json:"label"`
}

type PersonalityMapEntry struct {
	Node        string `json:"node"`
	Personality string `json:"personality"`
	Version     string `json:"version"`
}

type NodeAvailability struct {
	Node             string `json:"node"`
	AvailableFromMS  int64  `json:"available_from_ms"`
	AvailableUntilMS int64  `json:"available_until_ms"`
}

type RequestedSwap struct {
	Node          string `json:"node"`
	ToPersonality string `json:"to_personality"`
	ToVersion     string `json:"to_version"`
	Reason        string `json:"reason"`
	DeadlineMS    *int64 `json:"deadline_ms,omitempty"`
}

type Inputs struct {
	PersonalityMap   []PersonalityMapEntry `json:"personality_map"`
	NodeAvailability []NodeAvailability    `json:"node_availability"`
	SwapCostModel    []CostModel           `json:"swap_cost_model"`
	WorkloadWindows  []WorkloadWindow      `json:"workload_windows"`
	RequestedSwaps   []RequestedSwap       `json:"requested_swaps"`
}

type Schedule struct {
	Schema     string     `json:"schema"`
	Label      Label      `json:"label"`
	Inputs     Inputs     `json:"inputs"`
	Schedule   []Entry    `json:"schedule"`
	Invariants Invariants `json:"invariants"`
	Metrics    Metrics    `json:"metrics"`
}

// Build produces a deterministic schedule. It refuses invalid or overlapping requests.
func Build(in Input) (Schedule, error) {
	if !in.Label.valid() {
		return Schedule{}, fmt.Errorf("schedule: invalid label %q", in.Label)
	}
	nodes, err := indexNodes(in.Nodes)
	if err != nil {
		return Schedule{}, err
	}
	costs, err := normalizeCosts(in.CostModels)
	if err != nil {
		return Schedule{}, err
	}
	workloads, err := normalizeWorkloads(in.WorkloadWindows, nodes)
	if err != nil {
		return Schedule{}, err
	}
	workloadsByNode := map[string][]WorkloadWindow{}
	for _, w := range workloads {
		workloadsByNode[w.Node] = append(workloadsByNode[w.Node], w)
	}
	reqs, err := normalizeRequests(in.Requests, nodes)
	if err != nil {
		return Schedule{}, err
	}

	out := Schedule{
		Schema: Schema,
		Label:  in.Label,
		Inputs: Inputs{
			PersonalityMap:   personalityMap(in.Nodes),
			NodeAvailability: nodeAvailability(in.Nodes),
			SwapCostModel:    append([]CostModel(nil), costs...),
			WorkloadWindows:  append([]WorkloadWindow(nil), workloads...),
			RequestedSwaps:   requestedSwaps(reqs),
		},
		Invariants: Invariants{
			NoDispatchToDrainingOrLoadingNode: true,
			OneInflightSwapPerNode:            true,
			RollbackOnVerifyFailure:           true,
			DeterministicOrdering:             true,
		},
		Metrics: Metrics{Label: in.Label},
	}

	type planned struct {
		entry Entry
		order int
	}
	var plans []planned
	for _, req := range reqs {
		n := nodes[req.Node]
		cost, ok := selectCost(costs, n)
		if !ok {
			return Schedule{}, fmt.Errorf("schedule: no swap cost model for node %q (class %q)", n.ID, n.Class)
		}
		start, err := placeStart(n, cost, workloadsByNode[n.ID], req.DeadlineMS)
		if err != nil {
			return Schedule{}, err
		}
		entry := buildEntry(n, req, cost, start, in.Label)
		plans = append(plans, planned{entry: entry, order: req.RequestOrder})
	}

	sort.Slice(plans, func(i, j int) bool {
		a, b := plans[i].entry, plans[j].entry
		if a.Windows.Quiesce.StartMS != b.Windows.Quiesce.StartMS {
			return a.Windows.Quiesce.StartMS < b.Windows.Quiesce.StartMS
		}
		if a.Node != b.Node {
			return a.Node < b.Node
		}
		return plans[i].order < plans[j].order
	})

	for i := range plans {
		plans[i].entry.Index = i
		out.Schedule = append(out.Schedule, plans[i].entry)
		if plans[i].entry.Metrics.UnroutableMS > out.Metrics.MaxUnroutableMS {
			out.Metrics.MaxUnroutableMS = plans[i].entry.Metrics.UnroutableMS
		}
		out.Metrics.TotalUnroutableNodeMS += plans[i].entry.Metrics.UnroutableMS
	}
	out.Metrics.SwapCount = len(out.Schedule)

	if err := validateNoOverlaps(out.Schedule); err != nil {
		return Schedule{}, err
	}
	return out, nil
}

func indexNodes(nodes []Node) (map[string]Node, error) {
	if len(nodes) == 0 {
		return nil, errors.New("schedule: at least one node is required")
	}
	out := make(map[string]Node, len(nodes))
	for _, n := range nodes {
		if n.ID == "" {
			return nil, errors.New("schedule: node id is required")
		}
		if n.Class != "S" && n.Class != "M" && n.Class != "L" {
			return nil, fmt.Errorf("schedule: node %q has invalid class %q", n.ID, n.Class)
		}
		if n.AvailableUntilMS < n.AvailableFromMS {
			return nil, fmt.Errorf("schedule: node %q has negative availability window", n.ID)
		}
		if n.CurrentPersonality.Personality == "" || n.CurrentPersonality.Version == "" {
			return nil, fmt.Errorf("schedule: node %q missing current personality", n.ID)
		}
		if _, exists := out[n.ID]; exists {
			return nil, fmt.Errorf("schedule: duplicate node %q", n.ID)
		}
		out[n.ID] = n
	}
	return out, nil
}

func normalizeCosts(costs []CostModel) ([]CostModel, error) {
	if len(costs) == 0 {
		return nil, errors.New("schedule: at least one swap cost model is required")
	}
	out := append([]CostModel(nil), costs...)
	for i, c := range out {
		if c.Selector.Node == "" && c.Selector.Class == "" {
			return nil, fmt.Errorf("schedule: cost model[%d] requires selector.node or selector.class", i)
		}
		if c.Selector.Class != "" && c.Selector.Class != "S" && c.Selector.Class != "M" && c.Selector.Class != "L" {
			return nil, fmt.Errorf("schedule: cost model[%d] has invalid class %q", i, c.Selector.Class)
		}
		if !c.Label.valid() {
			return nil, fmt.Errorf("schedule: cost model[%d] has invalid label %q", i, c.Label)
		}
		for _, v := range []struct {
			name string
			ms   int64
		}{
			{"quiesce_ms", c.QuiesceMS},
			{"drain_ms", c.DrainMS},
			{"load_ms", c.LoadMS},
			{"verify_ms", c.VerifyMS},
			{"activate_ms", c.ActivateMS},
			{"resume_ms", c.ResumeMS},
		} {
			if v.ms < 0 {
				return nil, fmt.Errorf("schedule: cost model[%d] has negative %s", i, v.name)
			}
		}
	}
	sort.Slice(out, func(i, j int) bool {
		// Deterministic echo ordering: node-specific first, then class, then lexical.
		ni, nj := out[i].Selector.Node != "", out[j].Selector.Node != ""
		if ni != nj {
			return ni
		}
		if out[i].Selector.Node != out[j].Selector.Node {
			return out[i].Selector.Node < out[j].Selector.Node
		}
		if out[i].Selector.Class != out[j].Selector.Class {
			return out[i].Selector.Class < out[j].Selector.Class
		}
		return i < j
	})
	return out, nil
}

func normalizeWorkloads(windows []WorkloadWindow, nodes map[string]Node) ([]WorkloadWindow, error) {
	out := append([]WorkloadWindow(nil), windows...)
	for i, w := range out {
		if w.Node == "" {
			return nil, fmt.Errorf("schedule: workload_windows[%d] missing node", i)
		}
		if _, ok := nodes[w.Node]; !ok {
			return nil, fmt.Errorf("schedule: workload window references unknown node %q", w.Node)
		}
		if w.EndMS < w.StartMS {
			return nil, fmt.Errorf("schedule: workload window for node %q has negative duration", w.Node)
		}
	}
	sort.Slice(out, func(i, j int) bool {
		if out[i].Node != out[j].Node {
			return out[i].Node < out[j].Node
		}
		if out[i].StartMS != out[j].StartMS {
			return out[i].StartMS < out[j].StartMS
		}
		if out[i].EndMS != out[j].EndMS {
			return out[i].EndMS < out[j].EndMS
		}
		return out[i].Name < out[j].Name
	})
	return out, nil
}

func normalizeRequests(reqs []SwapRequest, nodes map[string]Node) ([]SwapRequest, error) {
	if len(reqs) == 0 {
		return nil, errors.New("schedule: at least one swap request is required")
	}
	out := make([]SwapRequest, len(reqs))
	copy(out, reqs)
	seen := map[string]bool{}
	for i := range out {
		out[i].RequestOrder = i
		r := out[i]
		if r.Node == "" {
			return nil, fmt.Errorf("schedule: request[%d] missing node", i)
		}
		n, ok := nodes[r.Node]
		if !ok {
			return nil, fmt.Errorf("schedule: request[%d] references unknown node %q", i, r.Node)
		}
		if r.To.Personality == "" || r.To.Version == "" {
			return nil, fmt.Errorf("schedule: request[%d] missing target personality", i)
		}
		if r.Reason == "" {
			return nil, fmt.Errorf("schedule: request[%d] missing reason", i)
		}
		if seen[r.Node] {
			return nil, fmt.Errorf("schedule: node %q has more than one requested swap (one in-flight swap per node)", r.Node)
		}
		seen[r.Node] = true
		if n.CurrentPersonality.Personality == r.To.Personality && n.CurrentPersonality.Version == r.To.Version {
			return nil, fmt.Errorf("schedule: node %q already runs requested personality %s@%s", r.Node, r.To.Personality, r.To.Version)
		}
		if r.DeadlineMS != nil && *r.DeadlineMS < 0 {
			return nil, fmt.Errorf("schedule: request[%d] has negative deadline", i)
		}
	}
	return out, nil
}

func personalityMap(nodes []Node) []PersonalityMapEntry {
	out := make([]PersonalityMapEntry, 0, len(nodes))
	for _, n := range nodes {
		out = append(out, PersonalityMapEntry{Node: n.ID, Personality: n.CurrentPersonality.Personality, Version: n.CurrentPersonality.Version})
	}
	sort.Slice(out, func(i, j int) bool { return out[i].Node < out[j].Node })
	return out
}

func nodeAvailability(nodes []Node) []NodeAvailability {
	out := make([]NodeAvailability, 0, len(nodes))
	for _, n := range nodes {
		out = append(out, NodeAvailability{Node: n.ID, AvailableFromMS: n.AvailableFromMS, AvailableUntilMS: n.AvailableUntilMS})
	}
	sort.Slice(out, func(i, j int) bool { return out[i].Node < out[j].Node })
	return out
}

func requestedSwaps(reqs []SwapRequest) []RequestedSwap {
	out := make([]RequestedSwap, 0, len(reqs))
	for _, r := range reqs {
		out = append(out, RequestedSwap{Node: r.Node, ToPersonality: r.To.Personality, ToVersion: r.To.Version, Reason: r.Reason, DeadlineMS: r.DeadlineMS})
	}
	return out
}

func selectCost(costs []CostModel, n Node) (CostModel, bool) {
	var (
		classMatch *CostModel
	)
	for i := range costs {
		c := costs[i]
		if c.Selector.Node == n.ID {
			cp := c
			return cp, true
		}
		if c.Selector.Node == "" && c.Selector.Class == n.Class {
			cp := c
			classMatch = &cp
		}
	}
	if classMatch != nil {
		return *classMatch, true
	}
	return CostModel{}, false
}

func placeStart(n Node, cost CostModel, windows []WorkloadWindow, deadline *int64) (int64, error) {
	start := n.AvailableFromMS
	total := cost.QuiesceMS + cost.DrainMS + cost.LoadMS + cost.VerifyMS + cost.ActivateMS + cost.ResumeMS
	if total < 0 {
		return 0, fmt.Errorf("schedule: negative total swap duration for node %q", n.ID)
	}
	// Place at the earliest boundary not inside a workload window.
	for {
		end := start + total
		if end > n.AvailableUntilMS {
			return 0, fmt.Errorf("schedule: node %q cannot fit swap within availability window [%d,%d]", n.ID, n.AvailableFromMS, n.AvailableUntilMS)
		}
		conflict := false
		for _, w := range windows {
			if overlaps(start, end, w.StartMS, w.EndMS) {
				// Move to end of conflicting workload window and retry.
				if w.EndMS > start {
					start = w.EndMS
				} else {
					start = end
				}
				conflict = true
				break
			}
		}
		if !conflict {
			if deadline != nil && end > *deadline {
				return 0, fmt.Errorf("schedule: node %q swap misses deadline %d (earliest completion %d)", n.ID, *deadline, end)
			}
			return start, nil
		}
	}
}

func overlaps(aStart, aEnd, bStart, bEnd int64) bool {
	// Half-open intervals [start,end) do not conflict at a boundary.
	return aStart < bEnd && bStart < aEnd
}

func buildEntry(n Node, req SwapRequest, cost CostModel, start int64, label Label) Entry {
	q := Window{StartMS: start, EndMS: start + cost.QuiesceMS}
	d := Window{StartMS: q.EndMS, EndMS: q.EndMS + cost.DrainMS}
	l := Window{StartMS: d.EndMS, EndMS: d.EndMS + cost.LoadMS}
	v := Window{StartMS: l.EndMS, EndMS: l.EndMS + cost.VerifyMS}
	a := Window{StartMS: v.EndMS, EndMS: v.EndMS + cost.ActivateMS}
	r := Window{StartMS: a.EndMS, EndMS: a.EndMS + cost.ResumeMS}

	// Rollback on verify failure: reload previous known-good, verify, activate, resume.
	rbLoad := Window{StartMS: v.EndMS, EndMS: v.EndMS + cost.LoadMS}
	rbVerify := Window{StartMS: rbLoad.EndMS, EndMS: rbLoad.EndMS + cost.VerifyMS}
	rbActivate := Window{StartMS: rbVerify.EndMS, EndMS: rbVerify.EndMS + cost.ActivateMS}
	rbResume := Window{StartMS: rbActivate.EndMS, EndMS: rbActivate.EndMS + cost.ResumeMS}

	unroutable := Window{StartMS: q.StartMS, EndMS: r.EndMS}
	total := r.EndMS - q.StartMS
	return Entry{
		Node:   n.ID,
		From:   n.CurrentPersonality,
		To:     req.To,
		Reason: req.Reason,
		Windows: Windows{
			Quiesce:  q,
			Drain:    d,
			Load:     l,
			Verify:   v,
			Activate: a,
			Resume:   r,
		},
		Unroutable: unroutable,
		Rollback: Rollback{
			On: "verify_failure",
			Windows: RollbackWindows{
				Load:     rbLoad,
				Verify:   rbVerify,
				Activate: rbActivate,
				Resume:   rbResume,
			},
		},
		Metrics: EntryMetrics{
			SwapTotalMS:  total,
			UnroutableMS: unroutable.EndMS - unroutable.StartMS,
			Label:        label,
		},
	}
}

func validateNoOverlaps(entries []Entry) error {
	byNode := map[string][]Entry{}
	for _, e := range entries {
		byNode[e.Node] = append(byNode[e.Node], e)
	}
	for node, es := range byNode {
		sort.Slice(es, func(i, j int) bool { return es[i].Unroutable.StartMS < es[j].Unroutable.StartMS })
		for i := 1; i < len(es); i++ {
			prev, cur := es[i-1], es[i]
			if overlaps(prev.Unroutable.StartMS, prev.Unroutable.EndMS, cur.Unroutable.StartMS, cur.Unroutable.EndMS) {
				return fmt.Errorf("schedule: node %q has overlapping swaps [%d,%d) and [%d,%d)", node, prev.Unroutable.StartMS, prev.Unroutable.EndMS, cur.Unroutable.StartMS, cur.Unroutable.EndMS)
			}
		}
	}
	return nil
}
