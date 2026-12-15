package schedule

import (
	"encoding/json"
	"reflect"
	"testing"
)

func testInput() Input {
	return Input{
		Label: LabelTarget,
		Nodes: []Node{
			{
				ID: "node-a", Class: "S", AvailableFromMS: 0, AvailableUntilMS: 10000,
				CurrentPersonality: PersonalityRef{Personality: "gemm", Version: "1.0.0"},
			},
			{
				ID: "node-b", Class: "S", AvailableFromMS: 0, AvailableUntilMS: 10000,
				CurrentPersonality: PersonalityRef{Personality: "gemm", Version: "1.0.0"},
			},
		},
		CostModels: []CostModel{
			{
				Selector:  CostSelector{Class: "S"},
				QuiesceMS: 1, DrainMS: 2, LoadMS: 50, VerifyMS: 5, ActivateMS: 1, ResumeMS: 1,
				Label: LabelTarget,
			},
		},
		WorkloadWindows: []WorkloadWindow{
			{Node: "node-a", StartMS: 0, EndMS: 20, Name: "busy"},
		},
		Requests: []SwapRequest{
			{Node: "node-a", To: PersonalityRef{Personality: "kv", Version: "1.0.0"}, Reason: "phase change"},
			{Node: "node-b", To: PersonalityRef{Personality: "kv", Version: "1.0.0"}, Reason: "phase change"},
		},
	}
}

func TestBuildDeterministic(t *testing.T) {
	in := testInput()
	a, err := Build(in)
	if err != nil {
		t.Fatal(err)
	}
	b, err := Build(in)
	if err != nil {
		t.Fatal(err)
	}
	ja, _ := json.Marshal(a)
	jb, _ := json.Marshal(b)
	if string(ja) != string(jb) {
		t.Fatalf("schedule not deterministic:\n%s\n%s", ja, jb)
	}
	if a.Schema != Schema {
		t.Fatalf("schema: %s", a.Schema)
	}
	if !a.Invariants.DeterministicOrdering || !a.Invariants.OneInflightSwapPerNode || !a.Invariants.NoDispatchToDrainingOrLoadingNode || !a.Invariants.RollbackOnVerifyFailure {
		t.Fatalf("invariants not set: %+v", a.Invariants)
	}
}

func TestBuildOrdersAndWindows(t *testing.T) {
	s, err := Build(testInput())
	if err != nil {
		t.Fatal(err)
	}
	if len(s.Schedule) != 2 {
		t.Fatalf("len=%d", len(s.Schedule))
	}
	// node-b has no workload window, so it can start at 0; node-a must wait until 20.
	if s.Schedule[0].Node != "node-b" {
		t.Fatalf("first entry node=%s want node-b (earliest feasible)", s.Schedule[0].Node)
	}
	if s.Schedule[0].Windows.Quiesce.StartMS != 0 {
		t.Fatalf("node-b start=%d", s.Schedule[0].Windows.Quiesce.StartMS)
	}
	if s.Schedule[1].Node != "node-a" {
		t.Fatalf("second entry node=%s", s.Schedule[1].Node)
	}
	if s.Schedule[1].Windows.Quiesce.StartMS != 20 {
		t.Fatalf("node-a start=%d want 20 (after workload window)", s.Schedule[1].Windows.Quiesce.StartMS)
	}
	// Ordered phases.
	w := s.Schedule[0].Windows
	if !(w.Quiesce.StartMS <= w.Quiesce.EndMS && w.Quiesce.EndMS == w.Drain.StartMS && w.Drain.EndMS == w.Load.StartMS && w.Load.EndMS == w.Verify.StartMS && w.Verify.EndMS == w.Activate.StartMS && w.Activate.EndMS == w.Resume.StartMS) {
		t.Fatalf("windows not contiguous/ordered: %+v", w)
	}
}

func TestBuildMarksUnroutableDuringSwap(t *testing.T) {
	s, err := Build(testInput())
	if err != nil {
		t.Fatal(err)
	}
	for _, e := range s.Schedule {
		if e.Unroutable.StartMS != e.Windows.Quiesce.StartMS {
			t.Fatalf("node %s unroutable start=%d quiesce start=%d", e.Node, e.Unroutable.StartMS, e.Windows.Quiesce.StartMS)
		}
		if e.Unroutable.EndMS != e.Windows.Resume.EndMS {
			t.Fatalf("node %s unroutable end=%d resume end=%d", e.Node, e.Unroutable.EndMS, e.Windows.Resume.EndMS)
		}
		if e.Metrics.UnroutableMS != e.Unroutable.EndMS-e.Unroutable.StartMS {
			t.Fatalf("node %s unroutable metric mismatch", e.Node)
		}
	}
}

func TestBuildRollbackOnVerifyFailure(t *testing.T) {
	s, err := Build(testInput())
	if err != nil {
		t.Fatal(err)
	}
	for _, e := range s.Schedule {
		rb := e.Rollback
		if rb.On != "verify_failure" {
			t.Fatalf("rollback.on=%s", rb.On)
		}
		// Rollback starts at verify end (failure boundary) and restores previous known-good.
		if rb.Windows.Load.StartMS != e.Windows.Verify.EndMS {
			t.Fatalf("rollback load start=%d verify end=%d", rb.Windows.Load.StartMS, e.Windows.Verify.EndMS)
		}
		if rb.Windows.Load.EndMS != rb.Windows.Verify.StartMS || rb.Windows.Verify.EndMS != rb.Windows.Activate.StartMS || rb.Windows.Activate.EndMS != rb.Windows.Resume.StartMS {
			t.Fatalf("rollback windows not ordered: %+v", rb.Windows)
		}
		// Rollback uses same cost model durations.
		if rb.Windows.Load.EndMS-rb.Windows.Load.StartMS != e.Windows.Load.EndMS-e.Windows.Load.StartMS {
			t.Fatalf("rollback load duration differs from forward load")
		}
	}
}

func TestBuildRefusesOverlappingSwapOnSameNode(t *testing.T) {
	in := testInput()
	in.Requests = []SwapRequest{
		{Node: "node-a", To: PersonalityRef{Personality: "kv", Version: "1.0.0"}, Reason: "first"},
		{Node: "node-a", To: PersonalityRef{Personality: "router", Version: "1.0.0"}, Reason: "second"},
	}
	_, err := Build(in)
	if err == nil {
		t.Fatal("expected error for overlapping/duplicate node swap")
	}
}

func TestBuildRefusesUnknownNode(t *testing.T) {
	in := testInput()
	in.Requests = []SwapRequest{{Node: "node-z", To: PersonalityRef{Personality: "kv", Version: "1.0.0"}, Reason: "x"}}
	_, err := Build(in)
	if err == nil {
		t.Fatal("expected error")
	}
}

func TestBuildRefusesMissingCostModel(t *testing.T) {
	in := testInput()
	in.Nodes = append(in.Nodes, Node{ID: "node-m", Class: "M", AvailableFromMS: 0, AvailableUntilMS: 10000, CurrentPersonality: PersonalityRef{Personality: "gemm", Version: "1.0.0"}})
	in.Requests = append(in.Requests, SwapRequest{Node: "node-m", To: PersonalityRef{Personality: "kv", Version: "1.0.0"}, Reason: "x"})
	_, err := Build(in)
	if err == nil {
		t.Fatal("expected error for missing class M cost model")
	}
}

func TestBuildNodeCostModelOverridesClass(t *testing.T) {
	in := testInput()
	in.Requests = in.Requests[:1] // only node-a
	in.WorkloadWindows = nil
	in.CostModels = append(in.CostModels, CostModel{
		Selector:  CostSelector{Node: "node-a"},
		QuiesceMS: 1, DrainMS: 1, LoadMS: 10, VerifyMS: 1, ActivateMS: 1, ResumeMS: 1,
		Label: LabelDerived,
	})
	s, err := Build(in)
	if err != nil {
		t.Fatal(err)
	}
	if s.Schedule[0].Metrics.SwapTotalMS != 15 {
		t.Fatalf("swap_total_ms=%d want 15 (node override)", s.Schedule[0].Metrics.SwapTotalMS)
	}
}

func TestBuildRejectsDeadlineMiss(t *testing.T) {
	in := testInput()
	in.Requests = in.Requests[:1]
	in.WorkloadWindows = nil
	deadline := int64(10)
	in.Requests[0].DeadlineMS = &deadline
	_, err := Build(in)
	if err == nil {
		t.Fatal("expected deadline miss error")
	}
}

func TestBuildEmitsAggregateMetrics(t *testing.T) {
	s, err := Build(testInput())
	if err != nil {
		t.Fatal(err)
	}
	if s.Metrics.SwapCount != 2 {
		t.Fatalf("swap_count=%d", s.Metrics.SwapCount)
	}
	var sum int64
	var max int64
	for _, e := range s.Schedule {
		sum += e.Metrics.UnroutableMS
		if e.Metrics.UnroutableMS > max {
			max = e.Metrics.UnroutableMS
		}
	}
	if s.Metrics.TotalUnroutableNodeMS != sum || s.Metrics.MaxUnroutableMS != max {
		t.Fatalf("aggregate metrics mismatch: %+v sum=%d max=%d", s.Metrics, sum, max)
	}
}

func TestBuildJSONShape(t *testing.T) {
	s, err := Build(testInput())
	if err != nil {
		t.Fatal(err)
	}
	b, err := json.Marshal(s)
	if err != nil {
		t.Fatal(err)
	}
	var m map[string]any
	if err := json.Unmarshal(b, &m); err != nil {
		t.Fatal(err)
	}
	// Spot-check schema contract fields.
	if m["schema"] != Schema {
		t.Fatalf("schema=%v", m["schema"])
	}
	inputs := m["inputs"].(map[string]any)
	if _, ok := inputs["personality_map"]; !ok {
		t.Fatalf("missing personality_map")
	}
	entries := m["schedule"].([]any)
	first := entries[0].(map[string]any)
	for _, k := range []string{"windows", "unroutable", "rollback", "metrics"} {
		if _, ok := first[k]; !ok {
			t.Fatalf("missing %s", k)
		}
	}
	rb := first["rollback"].(map[string]any)
	if rb["on"] != "verify_failure" {
		t.Fatalf("rollback.on=%v", rb["on"])
	}
	// Ensure no unexpected null/empty due to bad tags.
	if reflect.ValueOf(first["from"]).IsZero() {
		t.Fatalf("from empty")
	}
}
