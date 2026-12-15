package bms

import (
	"encoding/binary"
	"errors"
	"hash/crc32"
)

const (
	Magic0   = byte('F')
	Magic1   = byte('S')
	Version0 = byte(0x00)

	FlagResponse = uint16(1 << 0)
	FlagError    = uint16(1 << 1)
	FlagEvent    = uint16(1 << 2)

	MaxPayload = 1024
)

const (
	MsgHello            = byte(0x01)
	MsgIdentify         = byte(0x02)
	MsgCapabilities     = byte(0x03)
	MsgBitstreamLoad    = byte(0x10)
	MsgBitstreamVerify  = byte(0x11)
	MsgBitstreamActivate = byte(0x12)
	MsgReset            = byte(0x20)
	MsgTelemetryRead    = byte(0x30)
	MsgRouteProgram     = byte(0x40)
	MsgFaultReport      = byte(0x50)
	MsgAttest           = byte(0x60)
)

const (
	CodeOK          = byte(0x00)
	CodeBadRequest  = byte(0x01)
	CodeUnsupported = byte(0x02)
	CodeBadState    = byte(0x03)
	CodeCRCMismatch = byte(0x04)
	CodeHashMismatch = byte(0x05)
	CodeTimeout     = byte(0x06)
	CodeBusy        = byte(0x07)
)

var (
	ErrFrame = errors.New("bms: invalid frame")
	ErrCRC   = errors.New("bms: crc mismatch")
)

type Frame struct {
	Version   byte
	MsgType   byte
	Flags     uint16
	RequestID uint32
	Payload   []byte
}

func Encode(f Frame) ([]byte, error) {
	if len(f.Payload) > MaxPayload {
		return nil, ErrFrame
	}
	buf := make([]byte, 12+len(f.Payload)+4)
	buf[0] = Magic0
	buf[1] = Magic1
	buf[2] = f.Version
	buf[3] = f.MsgType
	binary.LittleEndian.PutUint16(buf[4:6], f.Flags)
	binary.LittleEndian.PutUint32(buf[6:10], f.RequestID)
	binary.LittleEndian.PutUint16(buf[10:12], uint16(len(f.Payload)))
	copy(buf[12:], f.Payload)
	sum := crc32.ChecksumIEEE(buf[:12+len(f.Payload)])
	binary.LittleEndian.PutUint32(buf[12+len(f.Payload):], sum)
	return buf, nil
}

func Decode(buf []byte) (Frame, error) {
	if len(buf) < 16 {
		return Frame{}, ErrFrame
	}
	if buf[0] != Magic0 || buf[1] != Magic1 {
		return Frame{}, ErrFrame
	}
	n := int(binary.LittleEndian.Uint16(buf[10:12]))
	if n > MaxPayload || len(buf) != 16+n {
		return Frame{}, ErrFrame
	}
	want := binary.LittleEndian.Uint32(buf[12+n:])
	got := crc32.ChecksumIEEE(buf[:12+n])
	if want != got {
		return Frame{}, ErrCRC
	}
	payload := make([]byte, n)
	copy(payload, buf[12:12+n])
	return Frame{
		Version:   buf[2],
		MsgType:   buf[3],
		Flags:     binary.LittleEndian.Uint16(buf[4:6]),
		RequestID: binary.LittleEndian.Uint32(buf[6:10]),
		Payload:   payload,
	}, nil
}
