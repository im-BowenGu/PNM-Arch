package bms

import "testing"

func TestLifecycleHappyPath(t *testing.T) {
	n := NewNode()
	if err := n.Hello(); err != nil {
		t.Fatal(err)
	}
	var hash [32]byte
	hash[0] = 0x42
	if err := n.Load(hash); err != nil {
		t.Fatal(err)
	}
	if err := n.Verify(hash); err != nil {
		t.Fatal(err)
	}
	if err := n.Activate(); err != nil {
		t.Fatal(err)
	}
	if err := n.ProgramRoute(); err != nil {
		t.Fatal(err)
	}
	if err := n.MarkReady(); err != nil {
		t.Fatal(err)
	}
	if n.State != StateReady {
		t.Fatalf("state=%s", n.State)
	}
}

func TestVerifyMismatchFaults(t *testing.T) {
	n := NewNode()
	_ = n.Hello()
	var h1, h2 [32]byte
	h1[0] = 1
	h2[0] = 2
	_ = n.Load(h1)
	err := n.Verify(h2)
	if err != ErrHashMismatch {
		t.Fatalf("err=%v", err)
	}
	if n.State != StateFault {
		t.Fatalf("state=%s", n.State)
	}
}
