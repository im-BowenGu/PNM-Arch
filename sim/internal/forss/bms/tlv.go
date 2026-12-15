package bms

import (
	"encoding/binary"
	"errors"
)

var ErrTLV = errors.New("bms: invalid tlv")

// TLV is a single tag-length-value field. Len is implicit from len(Value).
type TLV struct {
	Tag   byte
	Value []byte
}

// EncodeTLVs encodes a sequence of TLVs into a payload buffer.
func EncodeTLVs(tlvs []TLV) ([]byte, error) {
	n := 0
	for _, t := range tlvs {
		if len(t.Value) > 0xff {
			return nil, ErrTLV
		}
		n += 2 + len(t.Value)
	}
	out := make([]byte, 0, n)
	for _, t := range tlvs {
		out = append(out, t.Tag, byte(len(t.Value)))
		out = append(out, t.Value...)
	}
	return out, nil
}

// DecodeTLVs decodes a TLV payload buffer.
func DecodeTLVs(buf []byte) ([]TLV, error) {
	var out []TLV
	for i := 0; i < len(buf); {
		if i+2 > len(buf) {
			return nil, ErrTLV
		}
		tag := buf[i]
		n := int(buf[i+1])
		i += 2
		if i+n > len(buf) {
			return nil, ErrTLV
		}
		v := make([]byte, n)
		copy(v, buf[i:i+n])
		out = append(out, TLV{Tag: tag, Value: v})
		i += n
	}
	return out, nil
}

// GetTLV returns the value of the first TLV with the given tag.
func GetTLV(tlvs []TLV, tag byte) ([]byte, bool) {
	for _, t := range tlvs {
		if t.Tag == tag {
			return t.Value, true
		}
	}
	return nil, false
}

func TLVBytes(tag byte, v []byte) TLV { return TLV{Tag: tag, Value: append([]byte(nil), v...)} }

func TLVU8(tag byte, v byte) TLV { return TLV{Tag: tag, Value: []byte{v}} }

func TLVU16(tag byte, v uint16) TLV {
	var b [2]byte
	binary.LittleEndian.PutUint16(b[:], v)
	return TLV{Tag: tag, Value: b[:]}
}

func TLVU32(tag byte, v uint32) TLV {
	var b [4]byte
	binary.LittleEndian.PutUint32(b[:], v)
	return TLV{Tag: tag, Value: b[:]}
}

func TLVHash(tag byte, h [32]byte) TLV {
	v := make([]byte, 32)
	copy(v, h[:])
	return TLV{Tag: tag, Value: v}
}

func AsU8(v []byte) (byte, error) {
	if len(v) != 1 {
		return 0, ErrTLV
	}
	return v[0], nil
}

func AsU16(v []byte) (uint16, error) {
	if len(v) != 2 {
		return 0, ErrTLV
	}
	return binary.LittleEndian.Uint16(v), nil
}

func AsU32(v []byte) (uint32, error) {
	if len(v) != 4 {
		return 0, ErrTLV
	}
	return binary.LittleEndian.Uint32(v), nil
}

func AsHash(v []byte) ([32]byte, error) {
	var h [32]byte
	if len(v) != 32 {
		return h, ErrTLV
	}
	copy(h[:], v)
	return h, nil
}

func AsString(v []byte) string { return string(v) }
