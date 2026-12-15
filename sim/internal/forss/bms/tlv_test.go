package bms

import "testing"

func TestTLVRoundTrip(t *testing.T) {
	in := []TLV{
		TLVU8(TagVersion, Version0),
		TLVU16(TagChunkLen, 0x1234),
		TLVU32(TagImageSize, 4096),
		TLVHash(TagImageHash, [32]byte{0: 0xaa, 31: 0xbb}),
		TLVBytes(TagNodeClass, []byte("S")),
	}
	buf, err := EncodeTLVs(in)
	if err != nil {
		t.Fatal(err)
	}
	out, err := DecodeTLVs(buf)
	if err != nil {
		t.Fatal(err)
	}
	if len(out) != len(in) {
		t.Fatalf("len=%d", len(out))
	}
	for i := range in {
		if out[i].Tag != in[i].Tag || string(out[i].Value) != string(in[i].Value) {
			t.Fatalf("tlv[%d] mismatch: %+v vs %+v", i, out[i], in[i])
		}
	}
	h, err := AsHash(out[3].Value)
	if err != nil {
		t.Fatal(err)
	}
	if h[0] != 0xaa || h[31] != 0xbb {
		t.Fatalf("hash mismatch: %x", h[:2])
	}
}

func TestFrameTLVRoundTrip(t *testing.T) {
	payload, err := EncodeTLVs([]TLV{
		TLVU8(TagStatus, CodeOK),
		TLVBytes(TagNodeState, []byte(StateManaged)),
		TLVU32(TagMemoryMB, 256),
	})
	if err != nil {
		t.Fatal(err)
	}
	req := Frame{Version: Version0, MsgType: MsgIdentify, Flags: FlagResponse, RequestID: 7, Payload: payload}
	wire, err := Encode(req)
	if err != nil {
		t.Fatal(err)
	}
	decoded, err := Decode(wire)
	if err != nil {
		t.Fatal(err)
	}
	tlvs, err := DecodeTLVs(decoded.Payload)
	if err != nil {
		t.Fatal(err)
	}
	if decoded.RequestID != 7 || decoded.MsgType != MsgIdentify {
		t.Fatalf("frame mismatch: %+v", decoded)
	}
	st, ok := GetTLV(tlvs, TagNodeState)
	if !ok || AsString(st) != string(StateManaged) {
		t.Fatalf("state tlv: %v %q", ok, st)
	}
	mb, _ := AsU32(mustGetTLV(t, tlvs, TagMemoryMB))
	if mb != 256 {
		t.Fatalf("memory_mb=%d", mb)
	}
}

func TestDecodeTLVRejectsTruncated(t *testing.T) {
	_, err := DecodeTLVs([]byte{0x01, 0x02, 0x00}) // declares 2 bytes, has 1
	if err != ErrTLV {
		t.Fatalf("err=%v", err)
	}
}

func mustGetTLV(t *testing.T, tlvs []TLV, tag byte) []byte {
	t.Helper()
	v, ok := GetTLV(tlvs, tag)
	if !ok {
		t.Fatalf("missing tag 0x%02x", tag)
	}
	return v
}
