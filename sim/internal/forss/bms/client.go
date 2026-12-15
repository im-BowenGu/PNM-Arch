package bms

// Client is a small in-memory host client that drives an Endpoint over encoded frames.
type Client struct {
	ep   *Endpoint
	next uint32
}

func NewClient(node *Node) *Client {
	return NewClientWithIdentity(node, DefaultIdentity())
}

func NewClientWithIdentity(node *Node, id Identity) *Client {
	return &Client{ep: NewEndpoint(node, id), next: 1}
}

func (c *Client) Endpoint() *Endpoint { return c.ep }

func (c *Client) NextRequestID() uint32 {
	id := c.next
	c.next++
	return id
}

// Send encodes req, delivers it to the endpoint as bytes, and decodes the response frame.
func (c *Client) Send(req Frame) (Response, error) {
	buf, err := Encode(req)
	if err != nil {
		return Response{}, err
	}
	out, err := c.ep.HandleBytes(buf)
	if err != nil {
		return Response{}, err
	}
	respFrame, err := Decode(out)
	if err != nil {
		return Response{}, err
	}
	return DecodeResponse(respFrame)
}

// Call builds and sends a request with a fresh request_id.
func (c *Client) Call(msgType byte, tlvs ...TLV) (Response, error) {
	req, err := BuildRequest(msgType, c.NextRequestID(), tlvs...)
	if err != nil {
		return Response{}, err
	}
	return c.Send(req)
}

func (c *Client) Hello() (Response, error) {
	req, err := HelloRequest(c.NextRequestID())
	if err != nil {
		return Response{}, err
	}
	return c.Send(req)
}

func (c *Client) Identify() (IdentifyInfo, Response, error) {
	req, err := IdentifyRequest(c.NextRequestID())
	if err != nil {
		return IdentifyInfo{}, Response{}, err
	}
	resp, err := c.Send(req)
	if err != nil {
		return IdentifyInfo{}, resp, err
	}
	info, err := DecodeIdentify(resp.TLVs)
	return info, resp, err
}

func (c *Client) Capabilities() (CapabilitiesInfo, Response, error) {
	req, err := CapabilitiesRequest(c.NextRequestID())
	if err != nil {
		return CapabilitiesInfo{}, Response{}, err
	}
	resp, err := c.Send(req)
	if err != nil {
		return CapabilitiesInfo{}, resp, err
	}
	info, err := DecodeCapabilities(resp.TLVs)
	return info, resp, err
}

func (c *Client) BitstreamLoad(hash [32]byte, size uint32) (Response, error) {
	req, err := BitstreamLoadRequest(c.NextRequestID(), hash, size)
	if err != nil {
		return Response{}, err
	}
	return c.Send(req)
}

func (c *Client) BitstreamVerify(hash [32]byte) (Response, error) {
	req, err := BitstreamVerifyRequest(c.NextRequestID(), hash)
	if err != nil {
		return Response{}, err
	}
	return c.Send(req)
}

func (c *Client) BitstreamActivate() (Response, error) {
	req, err := BitstreamActivateRequest(c.NextRequestID())
	if err != nil {
		return Response{}, err
	}
	return c.Send(req)
}

func (c *Client) Reset(kind byte) (Response, error) {
	req, err := ResetRequest(c.NextRequestID(), kind)
	if err != nil {
		return Response{}, err
	}
	return c.Send(req)
}

func (c *Client) TelemetryRead() (TelemetryInfo, Response, error) {
	req, err := TelemetryReadRequest(c.NextRequestID())
	if err != nil {
		return TelemetryInfo{}, Response{}, err
	}
	resp, err := c.Send(req)
	if err != nil {
		return TelemetryInfo{}, resp, err
	}
	info, err := DecodeTelemetry(resp.TLVs)
	return info, resp, err
}

func (c *Client) RouteProgram(bitmap []byte) (Response, error) {
	req, err := RouteProgramRequest(c.NextRequestID(), bitmap)
	if err != nil {
		return Response{}, err
	}
	return c.Send(req)
}

func (c *Client) Attest() (AttestInfo, Response, error) {
	req, err := AttestRequest(c.NextRequestID())
	if err != nil {
		return AttestInfo{}, Response{}, err
	}
	resp, err := c.Send(req)
	if err != nil {
		return AttestInfo{}, resp, err
	}
	info, err := DecodeAttest(resp.TLVs)
	return info, resp, err
}
