package link

import "testing"

func makeFlit(sop, eop bool, fill byte) Flit {
	var f Flit
	f.SOP = sop
	f.EOP = eop
	for i := range f.Payload {
		f.Payload[i] = fill + byte(i)
	}
	return f
}

func TestCRC16KnownVector(t *testing.T) {
	// CRC-16/CCITT-FALSE known vector: "123456789" -> 0x29B1
	got := CRC16CCITTFalse([]byte("123456789"))
	if got != 0x29B1 {
		t.Fatalf("CRC16 CCITT-FALSE(123456789) = 0x%04X, want 0x29B1", got)
	}
}

func TestBitExactDeliveryTwoNode(t *testing.T) {
	l := NewTwoNodeLink(TwoNodeConfig{Credits: 4, Latency: 2})

	const n = 64
	sent := make([]Flit, 0, n)
	recv := make([]Flit, 0, n)

	// B drains from A->B direction; A sends on A->B direction.
	drainB := func() {
		for {
			f, ok := l.AtoB.Drain()
			if !ok {
				return
			}
			recv = append(recv, f)
		}
	}

	for i := 0; i < n; i++ {
		f := makeFlit(i == 0, i == n-1, byte(i))
		for !l.AtoB.CanSend() {
			drainB()
			l.Step()
			if l.Now() > 200000 {
				t.Fatalf("timeout waiting for credit at send %d", i)
			}
		}
		want := f
		want.Seq = uint8(i) // Direction.Send assigns seq
		if err := l.AtoB.Send(f, l.Now()); err != nil {
			t.Fatalf("send %d: %v", i, err)
		}
		sent = append(sent, want)
		drainB()
		l.Step()
	}

	for len(recv) < n {
		drainB()
		l.Step()
		if l.Now() > 200000 {
			t.Fatalf("timeout: got %d/%d flits", len(recv), n)
		}
	}
	drainB()

	if len(recv) != len(sent) {
		t.Fatalf("count mismatch: got %d want %d", len(recv), len(sent))
	}
	for i := range sent {
		if recv[i] != sent[i] {
			t.Fatalf("flit %d mismatch:\n got: %+v\nwant: %+v", i, recv[i], sent[i])
		}
	}

	st := l.AtoB.Stats()
	if st.TxOK != n || st.RxOK != n {
		t.Fatalf("stats tx/rx = %d/%d, want %d/%d", st.TxOK, st.RxOK, n, n)
	}
	if st.CRCErr != 0 || st.Dropped != 0 || st.Overflow != 0 || st.SeqErr != 0 {
		t.Fatalf("unexpected errors: %+v", st)
	}
}

func TestBackpressureBlocksWithoutCredit(t *testing.T) {
	d := NewDirection(DirectionConfig{Name: "A->B", Credits: 2, Latency: 1})

	// Fill the credit window.
	for i := 0; i < 2; i++ {
		if err := d.Send(makeFlit(i == 0, false, byte(i)), 0); err != nil {
			t.Fatalf("send %d: %v", i, err)
		}
	}
	if d.CanSend() {
		t.Fatalf("expected no credits after filling window, got %d", d.Credits())
	}
	if err := d.Send(makeFlit(false, true, 0xFF), 0); err != ErrNoCredit {
		t.Fatalf("expected ErrNoCredit, got %v", err)
	}

	// Without draining, credits do not return.
	for tick := uint64(0); tick < 10; tick++ {
		d.Tick(tick)
	}
	if d.Credits() != 0 {
		t.Fatalf("credits returned without drain: %d", d.Credits())
	}

	// Drain one flit (B consumes it) -> credit return scheduled.
	// First deliver the in-flight flits.
	// They were sent at now=0 with latency=1, so deliverAt=1; Tick(0) didn't deliver, Tick(1) did.
	// We already ticked 0..9 above, so they are delivered.
	if d.RxLen() != 2 {
		t.Fatalf("expected 2 queued flits, got %d", d.RxLen())
	}
	got0, ok := d.Drain()
	if !ok {
		t.Fatal("drain failed")
	}
	if got0.Seq != 0 {
		t.Fatalf("seq=%d want 0", got0.Seq)
	}

	// Credit return is scheduled at next Tick with latency 1 from the tick it was scheduled.
	// Drain happened after the tick loop; next Tick call will schedule it.
	d.Tick(10) // schedules credit return (deliverAt=11)
	if d.Credits() != 0 {
		t.Fatalf("credit returned too early: %d", d.Credits())
	}
	d.Tick(11) // delivers credit
	if d.Credits() != 1 {
		t.Fatalf("expected 1 credit after drain+return, got %d", d.Credits())
	}

	// Can send one more now.
	if err := d.Send(makeFlit(false, true, 0xAA), 12); err != nil {
		t.Fatalf("send after credit return: %v", err)
	}

	// Deliver remaining.
	for tick := uint64(12); tick < 30; tick++ {
		d.Tick(tick)
	}
	got1, ok := d.Drain()
	if !ok {
		t.Fatal("drain second failed")
	}
	got2, ok := d.Drain()
	if !ok {
		t.Fatal("drain third failed")
	}
	if got1.Seq != 1 || got2.Seq != 2 {
		t.Fatalf("seqs = %d,%d want 1,2", got1.Seq, got2.Seq)
	}
	if got2.Payload[0] != 0xAA {
		t.Fatalf("payload mismatch: got %x want 0xAA", got2.Payload[0])
	}

	st := d.Stats()
	if st.TxOK != 3 || st.RxOK != 3 || st.CRCErr != 0 || st.Dropped != 0 {
		t.Fatalf("unexpected stats: %+v", st)
	}
}

func TestCRCDetectsBitErrorInjection(t *testing.T) {
	// Inject a single-bit error on the first transmitted frame only.
	inject := func(txCount uint64, _ Frame) int {
		if txCount == 0 {
			return 5 // flip one bit in payload/metadata
		}
		return -1
	}
	d := NewDirection(DirectionConfig{Name: "A->B", Credits: 4, Latency: 1, Inject: inject})

	// Send 3 flits at ticks 0,1,2.
	for i := 0; i < 3; i++ {
		if err := d.Send(makeFlit(i == 0, i == 2, byte(0x10+i)), uint64(i)); err != nil {
			t.Fatalf("send %d: %v", i, err)
		}
	}
	// Deliver in-flight frames.
	for tick := uint64(0); tick < 10; tick++ {
		d.Tick(tick)
	}

	// First flit dropped due to CRC; other two delivered.
	if d.RxLen() != 2 {
		t.Fatalf("rx len=%d want 2 (corrupted flit dropped)", d.RxLen())
	}
	f1, _ := d.Drain()
	f2, _ := d.Drain()
	if f1.Seq != 1 || f2.Seq != 2 {
		t.Fatalf("seqs=%d,%d want 1,2", f1.Seq, f2.Seq)
	}
	if f1.Payload[0] != 0x11 || f2.Payload[0] != 0x12 {
		t.Fatalf("payload mismatch: %x %x", f1.Payload[0], f2.Payload[0])
	}

	st := d.Stats()
	if st.TxOK != 3 || st.RxOK != 2 || st.CRCErr != 1 || st.Dropped != 1 {
		t.Fatalf("unexpected stats: %+v", st)
	}
	// Sequence gap is surfaced (saw seq 1 after missing seq 0).
	if st.SeqErr != 1 {
		t.Fatalf("seq_err=%d want 1", st.SeqErr)
	}

	// v0 policy: corrupted flit consumed a credit and did not return it.
	// Two drains return two credits; one remains lost to the CRC drop.
	for tick := uint64(10); tick < 20; tick++ {
		d.Tick(tick)
	}
	if d.Credits() != 3 {
		t.Fatalf("credits=%d want 3 (one lost to CRC drop)", d.Credits())
	}
}

func TestTwoNodeBackpressureAndDuplex(t *testing.T) {
	l := NewTwoNodeLink(TwoNodeConfig{Credits: 1, Latency: 2})

	// A->B fills the only credit.
	if err := l.AtoB.Send(makeFlit(true, true, 0xAA), l.Now()); err != nil {
		t.Fatalf("first send: %v", err)
	}
	if err := l.AtoB.Send(makeFlit(true, true, 0xBB), l.Now()); err != ErrNoCredit {
		t.Fatalf("expected backpressure, got %v", err)
	}

	// B->A is independent and still has credit.
	if err := l.BtoA.Send(makeFlit(true, true, 0xCC), l.Now()); err != nil {
		t.Fatalf("reverse direction should be independent: %v", err)
	}

	// Run until B receives A's flit, then drain to return credit.
	var gotAB, gotBA Flit
	var okAB, okBA bool
	for i := 0; i < 20; i++ {
		l.Step()
		if !okAB {
			gotAB, okAB = l.AtoB.Drain()
		}
		if !okBA {
			gotBA, okBA = l.BtoA.Drain()
		}
	}
	if !okAB || !okBA {
		t.Fatalf("delivery missing: A->B=%v B->A=%v", okAB, okBA)
	}
	if gotAB.Payload[0] != 0xAA || gotBA.Payload[0] != 0xCC {
		t.Fatalf("payload mismatch: ab=%x ba=%x", gotAB.Payload[0], gotBA.Payload[0])
	}

	// After drain+credit return, A->B can send again.
	for i := 0; i < 20 && !l.AtoB.CanSend(); i++ {
		l.Step()
	}
	if !l.AtoB.CanSend() {
		t.Fatal("credit did not return after drain")
	}
	if err := l.AtoB.Send(makeFlit(false, false, 0xDD), l.Now()); err != nil {
		t.Fatalf("send after credit return: %v", err)
	}
	for i := 0; i < 20; i++ {
		l.Step()
	}
	f, ok := l.AtoB.Drain()
	if !ok || f.Payload[0] != 0xDD {
		t.Fatalf("second flit not delivered bit-exact: ok=%v payload=%x", ok, f.Payload[0])
	}
}
