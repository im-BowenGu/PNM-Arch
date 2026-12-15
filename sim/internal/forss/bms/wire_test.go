package bms

import "testing"

func TestEncodeDecodeRoundTrip(t *testing.T) {
	in := Frame{Version: Version0, MsgType: MsgIdentify, RequestID: 42, Payload: []byte{0x01, 0x02, 0x03}}
	buf, err := Encode(in)
	if err != nil {
		t.Fatal(err)
	}
	out, err := Decode(buf)
	if err != nil {
		t.Fatal(err)
	}
	if out.MsgType != in.MsgType || out.RequestID != in.RequestID || string(out.Payload) != string(in.Payload) {
		t.Fatalf("round trip mismatch: %+v", out)
	}
}

func TestDecodeBadCRC(t *testing.T) {
	in := Frame{Version: Version0, MsgType: MsgHello, RequestID: 1}
	buf, err := Encode(in)
	if err != nil {
		t.Fatal(err)
	}
	buf[len(buf)-1] ^= 0xff
	_, err = Decode(buf)
	if err != ErrCRC {
		t.Fatalf("expected ErrCRC, got %v", err)
	}
}
