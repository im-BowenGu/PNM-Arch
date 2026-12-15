package bms

import "testing"

func TestIdempotentRequestID(t *testing.T) {
	n := NewNode()
	c := NewClient(n)

	// First HELLO succeeds and moves node to MANAGED.
	req, err := HelloRequest(100)
	if err != nil {
		t.Fatal(err)
	}
	resp1, err := c.Send(req)
	if err != nil {
		t.Fatal(err)
	}
	if !resp1.OK() {
		t.Fatalf("first hello not ok: %+v", resp1)
	}
	if n.State != StateManaged {
		t.Fatalf("state=%s", n.State)
	}

	// Replay same request_id + same payload returns the previous result.
	resp2, err := c.Send(req)
	if err != nil {
		t.Fatal(err)
	}
	if !resp2.OK() || resp2.RequestID != resp1.RequestID || resp2.Code != resp1.Code {
		t.Fatalf("replay mismatch: %+v vs %+v", resp1, resp2)
	}
	if n.State != StateManaged {
		t.Fatalf("state after replay=%s", n.State)
	}

	// Same request_id but different payload => BAD_REQUEST, no state change.
	other := req
	other.Payload = []byte{0x01, 0x00} // different TLV payload
	resp3, err := c.Send(other)
	if err != nil {
		t.Fatal(err)
	}
	if resp3.Code != CodeBadRequest {
		t.Fatalf("expected BAD_REQUEST, got %+v", resp3)
	}
	if n.State != StateManaged {
		t.Fatalf("state after conflict=%s", n.State)
	}
}

func TestFullBringUpTransactionSequence(t *testing.T) {
	n := NewNode()
	c := NewClient(n)

	// HELLO
	helloResp, err := c.Hello()
	if err != nil {
		t.Fatal(err)
	}
	if !helloResp.OK() {
		t.Fatalf("hello: %+v", helloResp)
	}

	// IDENTIFY
	id, idResp, err := c.Identify()
	if err != nil {
		t.Fatal(err)
	}
	if !idResp.OK() {
		t.Fatalf("identify: %+v", idResp)
	}
	if id.Serial != "forss-mock-0001" || id.NodeClass != "S" || id.NodeState != string(StateManaged) {
		t.Fatalf("identify info: %+v", id)
	}

	// CAPABILITIES
	caps, capsResp, err := c.Capabilities()
	if err != nil {
		t.Fatal(err)
	}
	if !capsResp.OK() || caps.Tier != 1 {
		t.Fatalf("caps: %+v %+v", caps, capsResp)
	}
	if caps.CapMask&CapBitstream == 0 || caps.CapMask&CapRouteProgram == 0 {
		t.Fatalf("cap mask missing bits: 0x%x", caps.CapMask)
	}

	// BITSTREAM_LOAD / VERIFY / ACTIVATE
	var hash [32]byte
	hash[0] = 0x5a
	hash[31] = 0xa5

	loadResp, err := c.BitstreamLoad(hash, 4096)
	if err != nil {
		t.Fatal(err)
	}
	if !loadResp.OK() {
		t.Fatalf("load: %+v", loadResp)
	}

	verifyResp, err := c.BitstreamVerify(hash)
	if err != nil {
		t.Fatal(err)
	}
	if !verifyResp.OK() {
		t.Fatalf("verify: %+v", verifyResp)
	}

	activateResp, err := c.BitstreamActivate()
	if err != nil {
		t.Fatal(err)
	}
	if !activateResp.OK() {
		t.Fatalf("activate: %+v", activateResp)
	}

	// ROUTE_PROGRAM
	routeResp, err := c.RouteProgram([]byte{0x01, 0x00, 0x02, 0x00})
	if err != nil {
		t.Fatal(err)
	}
	if !routeResp.OK() {
		t.Fatalf("route: %+v", routeResp)
	}

	// TELEMETRY_READ confirms state and active hash.
	tel, telResp, err := c.TelemetryRead()
	if err != nil {
		t.Fatal(err)
	}
	if !telResp.OK() {
		t.Fatalf("telemetry: %+v", telResp)
	}
	if tel.NodeState != string(StateRouted) || !tel.RouteInstalled {
		t.Fatalf("telemetry: %+v", tel)
	}
	if tel.ActiveHash != hash {
		t.Fatalf("active hash mismatch")
	}

	// ATTEST returns running manifest identity (active hash).
	att, attResp, err := c.Attest()
	if err != nil {
		t.Fatal(err)
	}
	if !attResp.OK() {
		t.Fatalf("attest: %+v", attResp)
	}
	if att.ActiveHash != hash || att.NodeState != string(StateRouted) {
		t.Fatalf("attest: %+v", att)
	}

	// RESET returns to MANAGED and clears runtime state.
	resetResp, err := c.Reset(ResetSoft)
	if err != nil {
		t.Fatal(err)
	}
	if !resetResp.OK() {
		t.Fatalf("reset: %+v", resetResp)
	}
	tel2, _, err := c.TelemetryRead()
	if err != nil {
		t.Fatal(err)
	}
	if tel2.NodeState != string(StateManaged) || tel2.RouteInstalled || tel2.ActiveHash != ([32]byte{}) {
		t.Fatalf("post-reset telemetry: %+v", tel2)
	}
}

func TestBadRequestUnknownVersion(t *testing.T) {
	n := NewNode()
	ep := NewEndpoint(n, DefaultIdentity())
	req := Frame{Version: 0xff, MsgType: MsgHello, RequestID: 1}
	resp, err := ep.Handle(req)
	if err != nil {
		t.Fatal(err)
	}
	decoded, err := DecodeResponse(resp)
	if err != nil {
		t.Fatal(err)
	}
	if decoded.Code != CodeUnsupported {
		t.Fatalf("code=%d", decoded.Code)
	}
}

func TestIdempotencyOnErrorResponse(t *testing.T) {
	n := NewNode() // DISCOVERED
	c := NewClient(n)
	// Activate without load/verify should fail with BAD_STATE.
	req, err := BitstreamActivateRequest(55)
	if err != nil {
		t.Fatal(err)
	}
	r1, err := c.Send(req)
	if err != nil {
		t.Fatal(err)
	}
	if r1.Code != CodeBadState {
		t.Fatalf("expected BAD_STATE, got %+v", r1)
	}
	// Replay same request_id/payload returns same error.
	r2, err := c.Send(req)
	if err != nil {
		t.Fatal(err)
	}
	if r2.Code != r1.Code || r2.RequestID != r1.RequestID {
		t.Fatalf("replay mismatch: %+v vs %+v", r1, r2)
	}
}
