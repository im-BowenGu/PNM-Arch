package main

import "testing"

func TestBuildTranscript(t *testing.T) {
	tr, err := buildTranscript()
	if err != nil {
		t.Fatalf("buildTranscript: %v", err)
	}
	if tr.Schema != "forss.bringup-transcript/v0" {
		t.Fatalf("schema=%q", tr.Schema)
	}
	if tr.Label != "derived" {
		t.Fatalf("label=%q", tr.Label)
	}
	if tr.Status != "ok" {
		t.Fatalf("status=%q", tr.Status)
	}
	if tr.FinalNodeState != "MANAGED" {
		t.Fatalf("final_node_state=%q", tr.FinalNodeState)
	}

	want := []string{
		"HELLO",
		"IDENTIFY",
		"CAPABILITIES",
		"BITSTREAM_LOAD",
		"BITSTREAM_VERIFY",
		"BITSTREAM_ACTIVATE",
		"ROUTE_PROGRAM",
		"TELEMETRY_READ",
		"ATTEST",
		"RESET",
	}
	if len(tr.Steps) != len(want) {
		t.Fatalf("steps=%d want %d", len(tr.Steps), len(want))
	}
	for i, name := range want {
		s := tr.Steps[i]
		if s.Step != i+1 {
			t.Fatalf("step %d: step=%d", i, s.Step)
		}
		if s.Request != name || s.Response != name {
			t.Fatalf("step %d: request=%q response=%q want %q", i, s.Request, s.Response, name)
		}
		if s.RequestID != uint32(i+1) {
			t.Fatalf("step %d: request_id=%d want %d", i, s.RequestID, i+1)
		}
		if s.Code != "OK" {
			t.Fatalf("step %d (%s): code=%q", i, name, s.Code)
		}
		if s.NodeState == "" {
			t.Fatalf("step %d (%s): empty node_state", i, name)
		}
	}

	// Key state transitions visible in the transcript.
	states := map[string]string{}
	for _, s := range tr.Steps {
		states[s.Request] = s.NodeState
	}
	if states["HELLO"] != "MANAGED" {
		t.Fatalf("HELLO node_state=%q", states["HELLO"])
	}
	if states["BITSTREAM_ACTIVATE"] != "PROGRAMMED" {
		t.Fatalf("BITSTREAM_ACTIVATE node_state=%q", states["BITSTREAM_ACTIVATE"])
	}
	if states["ROUTE_PROGRAM"] != "ROUTED" {
		t.Fatalf("ROUTE_PROGRAM node_state=%q", states["ROUTE_PROGRAM"])
	}
	if states["RESET"] != "MANAGED" {
		t.Fatalf("RESET node_state=%q", states["RESET"])
	}
}
