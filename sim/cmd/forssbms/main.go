package main

import (
	"encoding/json"
	"fmt"
	"os"

	"pnm/sim/internal/forss/bms"
)

const (
	schemaID      = "forss.bringup-transcript/v0"
	transcriptLbl = "derived"
)

type Step struct {
	Step      int    `json:"step"`
	Request   string `json:"request"`
	RequestID uint32 `json:"request_id"`
	Response  string `json:"response"`
	Code      string `json:"code"`
	NodeState string `json:"node_state"`
}

type Transcript struct {
	Schema         string `json:"schema"`
	Label          string `json:"label"`
	Status         string `json:"status"`
	ImageHashHex   string `json:"image_hash_hex"`
	ImageSizeBytes uint32 `json:"image_size_bytes"`
	Steps          []Step `json:"steps"`
	FinalNodeState string `json:"final_node_state"`
}

func main() {
	t, err := buildTranscript()
	if err != nil {
		fmt.Fprintln(os.Stderr, err)
		os.Exit(1)
	}
	enc := json.NewEncoder(os.Stdout)
	enc.SetIndent("", "  ")
	if err := enc.Encode(t); err != nil {
		fmt.Fprintln(os.Stderr, err)
		os.Exit(1)
	}
}

func buildTranscript() (Transcript, error) {
	node := bms.NewNode()
	c := bms.NewClient(node)

	var hash [32]byte
	hash[0] = 0x5a
	hash[31] = 0xa5
	const imageSize uint32 = 4096

	t := Transcript{
		Schema:         schemaID,
		Label:          transcriptLbl,
		Status:         "ok",
		ImageHashHex:   fmt.Sprintf("%x", hash[:]),
		ImageSizeBytes: imageSize,
	}

	add := func(name string, resp bms.Response) {
		t.Steps = append(t.Steps, Step{
			Step:      len(t.Steps) + 1,
			Request:   name,
			RequestID: resp.RequestID,
			Response:  msgName(resp.MsgType),
			Code:      codeName(resp.Code),
			NodeState: string(node.State),
		})
	}

	helloResp, err := c.Hello()
	if err != nil {
		return Transcript{}, fmt.Errorf("HELLO: %w", err)
	}
	add("HELLO", helloResp)
	if err := requireOK("HELLO", helloResp); err != nil {
		return Transcript{}, err
	}

	_, idResp, err := c.Identify()
	if err != nil {
		return Transcript{}, fmt.Errorf("IDENTIFY: %w", err)
	}
	add("IDENTIFY", idResp)
	if err := requireOK("IDENTIFY", idResp); err != nil {
		return Transcript{}, err
	}

	_, capsResp, err := c.Capabilities()
	if err != nil {
		return Transcript{}, fmt.Errorf("CAPABILITIES: %w", err)
	}
	add("CAPABILITIES", capsResp)
	if err := requireOK("CAPABILITIES", capsResp); err != nil {
		return Transcript{}, err
	}

	loadResp, err := c.BitstreamLoad(hash, imageSize)
	if err != nil {
		return Transcript{}, fmt.Errorf("BITSTREAM_LOAD: %w", err)
	}
	add("BITSTREAM_LOAD", loadResp)
	if err := requireOK("BITSTREAM_LOAD", loadResp); err != nil {
		return Transcript{}, err
	}

	verifyResp, err := c.BitstreamVerify(hash)
	if err != nil {
		return Transcript{}, fmt.Errorf("BITSTREAM_VERIFY: %w", err)
	}
	add("BITSTREAM_VERIFY", verifyResp)
	if err := requireOK("BITSTREAM_VERIFY", verifyResp); err != nil {
		return Transcript{}, err
	}

	activateResp, err := c.BitstreamActivate()
	if err != nil {
		return Transcript{}, fmt.Errorf("BITSTREAM_ACTIVATE: %w", err)
	}
	add("BITSTREAM_ACTIVATE", activateResp)
	if err := requireOK("BITSTREAM_ACTIVATE", activateResp); err != nil {
		return Transcript{}, err
	}

	routeResp, err := c.RouteProgram([]byte{0x01, 0x00, 0x02, 0x00})
	if err != nil {
		return Transcript{}, fmt.Errorf("ROUTE_PROGRAM: %w", err)
	}
	add("ROUTE_PROGRAM", routeResp)
	if err := requireOK("ROUTE_PROGRAM", routeResp); err != nil {
		return Transcript{}, err
	}

	_, telResp, err := c.TelemetryRead()
	if err != nil {
		return Transcript{}, fmt.Errorf("TELEMETRY_READ: %w", err)
	}
	add("TELEMETRY_READ", telResp)
	if err := requireOK("TELEMETRY_READ", telResp); err != nil {
		return Transcript{}, err
	}

	_, attestResp, err := c.Attest()
	if err != nil {
		return Transcript{}, fmt.Errorf("ATTEST: %w", err)
	}
	add("ATTEST", attestResp)
	if err := requireOK("ATTEST", attestResp); err != nil {
		return Transcript{}, err
	}

	resetResp, err := c.Reset(bms.ResetSoft)
	if err != nil {
		return Transcript{}, fmt.Errorf("RESET: %w", err)
	}
	add("RESET", resetResp)
	if err := requireOK("RESET", resetResp); err != nil {
		return Transcript{}, err
	}

	t.FinalNodeState = string(node.State)
	return t, nil
}

func requireOK(name string, resp bms.Response) error {
	if !resp.OK() {
		return fmt.Errorf("%s: response code %s (request_id=%d)", name, codeName(resp.Code), resp.RequestID)
	}
	return nil
}

func msgName(msgType byte) string {
	switch msgType {
	case bms.MsgHello:
		return "HELLO"
	case bms.MsgIdentify:
		return "IDENTIFY"
	case bms.MsgCapabilities:
		return "CAPABILITIES"
	case bms.MsgBitstreamLoad:
		return "BITSTREAM_LOAD"
	case bms.MsgBitstreamVerify:
		return "BITSTREAM_VERIFY"
	case bms.MsgBitstreamActivate:
		return "BITSTREAM_ACTIVATE"
	case bms.MsgReset:
		return "RESET"
	case bms.MsgTelemetryRead:
		return "TELEMETRY_READ"
	case bms.MsgRouteProgram:
		return "ROUTE_PROGRAM"
	case bms.MsgFaultReport:
		return "FAULT_REPORT"
	case bms.MsgAttest:
		return "ATTEST"
	default:
		return fmt.Sprintf("UNKNOWN_0x%02X", msgType)
	}
}

func codeName(code byte) string {
	switch code {
	case bms.CodeOK:
		return "OK"
	case bms.CodeBadRequest:
		return "BAD_REQUEST"
	case bms.CodeUnsupported:
		return "UNSUPPORTED"
	case bms.CodeBadState:
		return "BAD_STATE"
	case bms.CodeCRCMismatch:
		return "CRC_MISMATCH"
	case bms.CodeHashMismatch:
		return "HASH_MISMATCH"
	case bms.CodeTimeout:
		return "TIMEOUT"
	case bms.CodeBusy:
		return "BUSY"
	default:
		return fmt.Sprintf("UNKNOWN_0x%02X", code)
	}
}
