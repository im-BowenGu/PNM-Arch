package bms

import (
	"bytes"
)

// TLV tags for v0 BMS messages.
const (
	TagStatus         = byte(0x01)
	TagVersion        = byte(0x02)
	TagNodeState      = byte(0x03)
	TagNodeClass      = byte(0x10)
	TagDevice         = byte(0x11)
	TagMemoryMB       = byte(0x12)
	TagSerial         = byte(0x13)
	TagTier           = byte(0x20)
	TagCapMask        = byte(0x21)
	TagImageHash      = byte(0x30)
	TagImageSize      = byte(0x31)
	TagChunkOffset    = byte(0x32)
	TagChunkLen       = byte(0x33)
	TagResetKind      = byte(0x40)
	TagActiveHash     = byte(0x41)
	TagLoadedHash     = byte(0x42)
	TagRouteInstalled = byte(0x43)
	TagRouteBitmap    = byte(0x60)
)

// Capability bits (Tier 1 baseline).
const (
	CapIdentify     uint32 = 1 << 0
	CapReset        uint32 = 1 << 1
	CapBitstream    uint32 = 1 << 2
	CapTelemetry    uint32 = 1 << 3
	CapRouteProgram uint32 = 1 << 4
	CapAttest       uint32 = 1 << 5
)

// Reset kinds.
const (
	ResetSoft = byte(0x01)
)

// Node identity/config for the mock endpoint.
type Identity struct {
	NodeClass string
	Device    string
	MemoryMB  uint32
	Serial    string
	Tier      byte
	CapMask   uint32
}

func DefaultIdentity() Identity {
	return Identity{
		NodeClass: "S",
		Device:    "mock-fpga",
		MemoryMB:  256,
		Serial:    "forss-mock-0001",
		Tier:      1,
		CapMask:   CapIdentify | CapReset | CapBitstream | CapTelemetry | CapRouteProgram | CapAttest,
	}
}

// Request is a decoded BMS request.
type Request struct {
	MsgType   byte
	RequestID uint32
	TLVs      []TLV
}

// Frame encodes the request as a v0 frame.
func (r Request) Frame() Frame {
	payload, _ := EncodeTLVs(r.TLVs)
	return Frame{Version: Version0, MsgType: r.MsgType, RequestID: r.RequestID, Payload: payload}
}

// Response is a decoded BMS response.
type Response struct {
	MsgType   byte
	RequestID uint32
	Code      byte
	TLVs      []TLV
	Flags     uint16
}

func (r Response) OK() bool { return r.Flags&FlagError == 0 && r.Code == CodeOK }

// DecodeResponse decodes a response frame into a Response.
func DecodeResponse(f Frame) (Response, error) {
	if f.Flags&FlagResponse == 0 {
		return Response{}, ErrFrame
	}
	tlvs, err := DecodeTLVs(f.Payload)
	if err != nil {
		return Response{}, err
	}
	code := CodeOK
	if v, ok := GetTLV(tlvs, TagStatus); ok {
		b, err := AsU8(v)
		if err != nil {
			return Response{}, err
		}
		code = b
	} else if f.Flags&FlagError != 0 {
		code = CodeBadRequest
	}
	return Response{MsgType: f.MsgType, RequestID: f.RequestID, Code: code, TLVs: tlvs, Flags: f.Flags}, nil
}

// BuildRequest builds a request frame.
func BuildRequest(msgType byte, requestID uint32, tlvs ...TLV) (Frame, error) {
	payload, err := EncodeTLVs(tlvs)
	if err != nil {
		return Frame{}, err
	}
	return Frame{Version: Version0, MsgType: msgType, RequestID: requestID, Payload: payload}, nil
}

// BuildResponse builds a response frame for a request.
func BuildResponse(req Frame, code byte, tlvs ...TLV) (Frame, error) {
	all := make([]TLV, 0, 1+len(tlvs))
	all = append(all, TLVU8(TagStatus, code))
	all = append(all, tlvs...)
	payload, err := EncodeTLVs(all)
	if err != nil {
		return Frame{}, err
	}
	flags := FlagResponse
	if code != CodeOK {
		flags |= FlagError
	}
	return Frame{Version: Version0, MsgType: req.MsgType, Flags: flags, RequestID: req.RequestID, Payload: payload}, nil
}

// --- Request builders ---

func HelloRequest(requestID uint32) (Frame, error) {
	return BuildRequest(MsgHello, requestID, TLVU8(TagVersion, Version0))
}

func IdentifyRequest(requestID uint32) (Frame, error) {
	return BuildRequest(MsgIdentify, requestID)
}

func CapabilitiesRequest(requestID uint32) (Frame, error) {
	return BuildRequest(MsgCapabilities, requestID)
}

func BitstreamLoadRequest(requestID uint32, hash [32]byte, size uint32) (Frame, error) {
	return BuildRequest(MsgBitstreamLoad, requestID, TLVHash(TagImageHash, hash), TLVU32(TagImageSize, size))
}

func BitstreamVerifyRequest(requestID uint32, hash [32]byte) (Frame, error) {
	return BuildRequest(MsgBitstreamVerify, requestID, TLVHash(TagImageHash, hash))
}

func BitstreamActivateRequest(requestID uint32) (Frame, error) {
	return BuildRequest(MsgBitstreamActivate, requestID)
}

func ResetRequest(requestID uint32, kind byte) (Frame, error) {
	return BuildRequest(MsgReset, requestID, TLVU8(TagResetKind, kind))
}

func TelemetryReadRequest(requestID uint32) (Frame, error) {
	return BuildRequest(MsgTelemetryRead, requestID)
}

func RouteProgramRequest(requestID uint32, bitmap []byte) (Frame, error) {
	return BuildRequest(MsgRouteProgram, requestID, TLVBytes(TagRouteBitmap, bitmap))
}

func AttestRequest(requestID uint32) (Frame, error) {
	return BuildRequest(MsgAttest, requestID)
}

// --- Response decoders ---

type IdentifyInfo struct {
	NodeClass string
	Device    string
	MemoryMB  uint32
	Serial    string
	NodeState string
}

func DecodeIdentify(tlvs []TLV) (IdentifyInfo, error) {
	var info IdentifyInfo
	if v, ok := GetTLV(tlvs, TagNodeClass); ok {
		info.NodeClass = AsString(v)
	}
	if v, ok := GetTLV(tlvs, TagDevice); ok {
		info.Device = AsString(v)
	}
	if v, ok := GetTLV(tlvs, TagMemoryMB); ok {
		n, err := AsU32(v)
		if err != nil {
			return IdentifyInfo{}, err
		}
		info.MemoryMB = n
	}
	if v, ok := GetTLV(tlvs, TagSerial); ok {
		info.Serial = AsString(v)
	}
	if v, ok := GetTLV(tlvs, TagNodeState); ok {
		info.NodeState = AsString(v)
	}
	return info, nil
}

type CapabilitiesInfo struct {
	Tier    byte
	CapMask uint32
}

func DecodeCapabilities(tlvs []TLV) (CapabilitiesInfo, error) {
	var info CapabilitiesInfo
	if v, ok := GetTLV(tlvs, TagTier); ok {
		b, err := AsU8(v)
		if err != nil {
			return CapabilitiesInfo{}, err
		}
		info.Tier = b
	}
	if v, ok := GetTLV(tlvs, TagCapMask); ok {
		m, err := AsU32(v)
		if err != nil {
			return CapabilitiesInfo{}, err
		}
		info.CapMask = m
	}
	return info, nil
}

type TelemetryInfo struct {
	NodeState      string
	ActiveHash     [32]byte
	LoadedHash     [32]byte
	RouteInstalled bool
}

func DecodeTelemetry(tlvs []TLV) (TelemetryInfo, error) {
	var info TelemetryInfo
	if v, ok := GetTLV(tlvs, TagNodeState); ok {
		info.NodeState = AsString(v)
	}
	if v, ok := GetTLV(tlvs, TagActiveHash); ok {
		h, err := AsHash(v)
		if err != nil {
			return TelemetryInfo{}, err
		}
		info.ActiveHash = h
	}
	if v, ok := GetTLV(tlvs, TagLoadedHash); ok {
		h, err := AsHash(v)
		if err != nil {
			return TelemetryInfo{}, err
		}
		info.LoadedHash = h
	}
	if v, ok := GetTLV(tlvs, TagRouteInstalled); ok {
		b, err := AsU8(v)
		if err != nil {
			return TelemetryInfo{}, err
		}
		info.RouteInstalled = b != 0
	}
	return info, nil
}

type AttestInfo struct {
	ActiveHash [32]byte
	NodeState  string
}

func DecodeAttest(tlvs []TLV) (AttestInfo, error) {
	var info AttestInfo
	if v, ok := GetTLV(tlvs, TagActiveHash); ok {
		h, err := AsHash(v)
		if err != nil {
			return AttestInfo{}, err
		}
		info.ActiveHash = h
	}
	if v, ok := GetTLV(tlvs, TagNodeState); ok {
		info.NodeState = AsString(v)
	}
	return info, nil
}

// --- Endpoint (mock node-side dispatcher with idempotency) ---

type Endpoint struct {
	Node     *Node
	Identity Identity

	hasLast     bool
	lastReqID   uint32
	lastPayload []byte
	lastResp    Frame
}

func NewEndpoint(n *Node, id Identity) *Endpoint {
	return &Endpoint{Node: n, Identity: id}
}

// HandleBytes decodes a request frame, dispatches it, and returns an encoded response frame.
func (e *Endpoint) HandleBytes(buf []byte) ([]byte, error) {
	req, err := Decode(buf)
	if err != nil {
		// Can't trust request_id on decode error; return a best-effort error frame.
		resp := Frame{Version: Version0, MsgType: 0x00, Flags: FlagResponse | FlagError, RequestID: 0}
		p, _ := EncodeTLVs([]TLV{TLVU8(TagStatus, CodeBadRequest)})
		resp.Payload = p
		out, encErr := Encode(resp)
		if encErr != nil {
			return nil, err
		}
		return out, nil
	}
	resp, err := e.Handle(req)
	if err != nil {
		return nil, err
	}
	return Encode(resp)
}

// Handle applies a request frame to the node and returns a response frame.
func (e *Endpoint) Handle(req Frame) (Frame, error) {
	if req.Version != Version0 {
		return BuildResponse(req, CodeUnsupported)
	}
	if req.Flags&(FlagResponse|FlagEvent) != 0 {
		return BuildResponse(req, CodeBadRequest)
	}

	// Idempotency: same request_id with same payload => replay; different payload => BAD_REQUEST.
	if e.hasLast && req.RequestID == e.lastReqID {
		if bytes.Equal(req.Payload, e.lastPayload) {
			return e.lastResp, nil
		}
		return BuildResponse(req, CodeBadRequest)
	}

	tlvs, err := DecodeTLVs(req.Payload)
	if err != nil {
		return BuildResponse(req, CodeBadRequest)
	}

	resp, err := e.dispatch(req, tlvs)
	if err != nil {
		return Frame{}, err
	}

	e.hasLast = true
	e.lastReqID = req.RequestID
	e.lastPayload = append([]byte(nil), req.Payload...)
	e.lastResp = resp
	return resp, nil
}

func (e *Endpoint) dispatch(req Frame, tlvs []TLV) (Frame, error) {
	switch req.MsgType {
	case MsgHello:
		return e.handleHello(req)
	case MsgIdentify:
		return e.handleIdentify(req)
	case MsgCapabilities:
		return e.handleCapabilities(req)
	case MsgBitstreamLoad:
		return e.handleBitstreamLoad(req, tlvs)
	case MsgBitstreamVerify:
		return e.handleBitstreamVerify(req, tlvs)
	case MsgBitstreamActivate:
		return e.handleBitstreamActivate(req)
	case MsgReset:
		return e.handleReset(req, tlvs)
	case MsgTelemetryRead:
		return e.handleTelemetry(req)
	case MsgRouteProgram:
		return e.handleRouteProgram(req, tlvs)
	case MsgAttest:
		return e.handleAttest(req)
	default:
		return BuildResponse(req, CodeUnsupported)
	}
}

func (e *Endpoint) handleHello(req Frame) (Frame, error) {
	if err := e.Node.Hello(); err != nil {
		return BuildResponse(req, CodeBadState)
	}
	return BuildResponse(req, CodeOK,
		TLVU8(TagVersion, Version0),
		TLVBytes(TagNodeState, []byte(e.Node.State)),
	)
}

func (e *Endpoint) handleIdentify(req Frame) (Frame, error) {
	return BuildResponse(req, CodeOK,
		TLVBytes(TagNodeClass, []byte(e.Identity.NodeClass)),
		TLVBytes(TagDevice, []byte(e.Identity.Device)),
		TLVU32(TagMemoryMB, e.Identity.MemoryMB),
		TLVBytes(TagSerial, []byte(e.Identity.Serial)),
		TLVBytes(TagNodeState, []byte(e.Node.State)),
	)
}

func (e *Endpoint) handleCapabilities(req Frame) (Frame, error) {
	return BuildResponse(req, CodeOK,
		TLVU8(TagTier, e.Identity.Tier),
		TLVU32(TagCapMask, e.Identity.CapMask),
	)
}

func (e *Endpoint) handleBitstreamLoad(req Frame, tlvs []TLV) (Frame, error) {
	v, ok := GetTLV(tlvs, TagImageHash)
	if !ok {
		return BuildResponse(req, CodeBadRequest)
	}
	h, err := AsHash(v)
	if err != nil {
		return BuildResponse(req, CodeBadRequest)
	}
	if err := e.Node.Load(h); err != nil {
		return BuildResponse(req, stateErrCode(err))
	}
	return BuildResponse(req, CodeOK, TLVHash(TagLoadedHash, e.Node.LoadedHash))
}

func (e *Endpoint) handleBitstreamVerify(req Frame, tlvs []TLV) (Frame, error) {
	v, ok := GetTLV(tlvs, TagImageHash)
	if !ok {
		return BuildResponse(req, CodeBadRequest)
	}
	h, err := AsHash(v)
	if err != nil {
		return BuildResponse(req, CodeBadRequest)
	}
	if err := e.Node.Verify(h); err != nil {
		return BuildResponse(req, stateErrCode(err))
	}
	return BuildResponse(req, CodeOK, TLVHash(TagActiveHash, e.Node.VerifiedHash))
}

func (e *Endpoint) handleBitstreamActivate(req Frame) (Frame, error) {
	if err := e.Node.Activate(); err != nil {
		return BuildResponse(req, stateErrCode(err))
	}
	return BuildResponse(req, CodeOK,
		TLVHash(TagActiveHash, e.Node.ActiveHash),
		TLVBytes(TagNodeState, []byte(e.Node.State)),
	)
}

func (e *Endpoint) handleReset(req Frame, tlvs []TLV) (Frame, error) {
	kind := ResetSoft
	if v, ok := GetTLV(tlvs, TagResetKind); ok {
		b, err := AsU8(v)
		if err != nil {
			return BuildResponse(req, CodeBadRequest)
		}
		kind = b
	}
	_ = kind
	// Soft reset returns node to a clean managed state (mock behavior).
	e.Node.State = StateManaged
	e.Node.LoadedHash = [32]byte{}
	e.Node.VerifiedHash = [32]byte{}
	e.Node.ActiveHash = [32]byte{}
	e.Node.RouteInstalled = false
	return BuildResponse(req, CodeOK, TLVBytes(TagNodeState, []byte(e.Node.State)))
}

func (e *Endpoint) handleTelemetry(req Frame) (Frame, error) {
	routeInstalled := byte(0)
	if e.Node.RouteInstalled {
		routeInstalled = 1
	}
	return BuildResponse(req, CodeOK,
		TLVBytes(TagNodeState, []byte(e.Node.State)),
		TLVHash(TagActiveHash, e.Node.ActiveHash),
		TLVHash(TagLoadedHash, e.Node.LoadedHash),
		TLVU8(TagRouteInstalled, routeInstalled),
	)
}

func (e *Endpoint) handleRouteProgram(req Frame, tlvs []TLV) (Frame, error) {
	if _, ok := GetTLV(tlvs, TagRouteBitmap); !ok {
		return BuildResponse(req, CodeBadRequest)
	}
	if err := e.Node.ProgramRoute(); err != nil {
		return BuildResponse(req, stateErrCode(err))
	}
	return BuildResponse(req, CodeOK, TLVBytes(TagNodeState, []byte(e.Node.State)))
}

func (e *Endpoint) handleAttest(req Frame) (Frame, error) {
	return BuildResponse(req, CodeOK,
		TLVHash(TagActiveHash, e.Node.ActiveHash),
		TLVBytes(TagNodeState, []byte(e.Node.State)),
	)
}

func stateErrCode(err error) byte {
	switch err {
	case ErrHashMismatch:
		return CodeHashMismatch
	case ErrBadState:
		return CodeBadState
	default:
		return CodeBadRequest
	}
}
