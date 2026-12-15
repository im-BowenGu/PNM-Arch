package link

import "errors"

const (
	// DefaultPayloadBytes is the v0 logical payload width (128 bits), matching
	// the PNM optical_link default data width.
	DefaultPayloadBytes = 16
	// DefaultCredits is the v0 receiver buffer depth in flits.
	DefaultCredits = 16
)

var (
	// ErrNoCredit indicates the sender has no available link credits.
	ErrNoCredit = errors.New("link: no credit")
)

// Flit is one logical FORSS link flit (v0). It carries the PNM flit discipline
// markers (SOP/EOP) and a fixed-width payload.
type Flit struct {
	SOP     bool
	EOP     bool
	Seq     uint8
	Payload [DefaultPayloadBytes]byte
}

// CanonicalBytes returns the deterministic byte encoding used for CRC.
// Layout: [flags][seq][payload...], flags bit0=SOP bit1=EOP.
func (f Flit) CanonicalBytes() []byte {
	var flags byte
	if f.SOP {
		flags |= 0x01
	}
	if f.EOP {
		flags |= 0x02
	}
	out := make([]byte, 2+DefaultPayloadBytes)
	out[0] = flags
	out[1] = f.Seq
	copy(out[2:], f.Payload[:])
	return out
}

// CRC16 computes CRC-16/CCITT-FALSE over the canonical flit encoding.
func (f Flit) CRC16() uint16 {
	return CRC16CCITTFalse(f.CanonicalBytes())
}

// CRC16CCITTFalse is CRC-16/CCITT-FALSE (poly 0x1021, init 0xFFFF).
// It matches the CRC family used by PNM for DMA/doorbell integrity.
func CRC16CCITTFalse(data []byte) uint16 {
	crc := uint16(0xFFFF)
	for _, b := range data {
		crc ^= uint16(b) << 8
		for i := 0; i < 8; i++ {
			if crc&0x8000 != 0 {
				crc = (crc << 1) ^ 0x1021
			} else {
				crc <<= 1
			}
		}
	}
	return crc
}

// Frame is the on-wire flit frame (logical flit bytes + hop CRC).
type Frame struct {
	Bytes [2 + DefaultPayloadBytes]byte
	CRC   uint16
}

// FrameFromFlit builds an on-wire frame for a flit.
func FrameFromFlit(f Flit) Frame {
	var fr Frame
	copy(fr.Bytes[:], f.CanonicalBytes())
	fr.CRC = CRC16CCITTFalse(fr.Bytes[:])
	return fr
}

// Flit decodes the logical flit from the on-wire bytes.
func (fr Frame) Flit() Flit {
	return decodeCanonical(fr.Bytes[:])
}

// Corrupt flips one bit in the on-wire frame (payload/metadata or CRC).
// bitIndex is counted over the canonical bytes followed by CRC hi/lo (big-endian).
func (fr *Frame) Corrupt(bitIndex int) {
	totalBits := (len(fr.Bytes) + 2) * 8
	bitIndex %= totalBits
	if bitIndex < 0 {
		bitIndex += totalBits
	}
	byteIndex := bitIndex / 8
	bit := uint8(1) << uint(bitIndex%8)
	if byteIndex < len(fr.Bytes) {
		fr.Bytes[byteIndex] ^= bit
		return
	}
	// flip CRC bytes (big-endian on wire: hi, lo)
	off := byteIndex - len(fr.Bytes)
	if off == 0 {
		fr.CRC ^= uint16(bit) << 8
	} else {
		fr.CRC ^= uint16(bit)
	}
}

func decodeCanonical(b []byte) Flit {
	var f Flit
	if len(b) < 2+DefaultPayloadBytes {
		return f
	}
	f.SOP = b[0]&0x01 != 0
	f.EOP = b[0]&0x02 != 0
	f.Seq = b[1]
	copy(f.Payload[:], b[2:2+DefaultPayloadBytes])
	return f
}

// Stats holds per-direction link counters (telemetry-visible in a real system).
type Stats struct {
	TxOK     uint64
	RxOK     uint64
	CRCErr   uint64
	SeqErr   uint64
	Overflow uint64
	Dropped  uint64
}

// BitInjector optionally corrupts a frame before it enters the wire.
// It returns the bit index to flip, or -1 for no corruption.
type BitInjector func(txCount uint64, fr Frame) int

type timedFrame struct {
	frame     Frame
	deliverAt uint64
}

type timedCredit struct {
	deliverAt uint64
}

// Direction is one logical one-way link (sender -> receiver) with credit flow
// control. It models a bounded-latency wire; it is deterministic and has no
// background goroutines.
type Direction struct {
	name    string
	latency uint64

	// sender side
	credits   int
	creditMax int
	nextSeq   uint8

	// receiver side
	rxQueue    []Flit
	expectSeq  uint8
	hasExpect  bool
	creditPool int // credits pending return (drained flits)

	// wire
	inFlight       []timedFrame
	creditInFlight []timedCredit
	inject         BitInjector

	stats Stats
}

// DirectionConfig configures a one-way link direction.
type DirectionConfig struct {
	Name    string
	Credits int
	// Latency is the delivery latency in ticks for both flits and credit returns.
	Latency uint64
	Inject  BitInjector
}

// NewDirection creates a one-way direction.
func NewDirection(cfg DirectionConfig) *Direction {
	credits := cfg.Credits
	if credits <= 0 {
		credits = DefaultCredits
	}
	return &Direction{
		name:      cfg.Name,
		latency:   cfg.Latency,
		credits:   credits,
		creditMax: credits,
		inject:    cfg.Inject,
		hasExpect: true, // expect seq 0 on a fresh link
	}
}

// CanSend reports whether one flit may be transmitted (credit available).
func (d *Direction) CanSend() bool { return d.credits > 0 }

// Credits returns currently available send credits.
func (d *Direction) Credits() int { return d.credits }

// Stats returns a copy of direction counters.
func (d *Direction) Stats() Stats { return d.stats }

// RxLen returns the number of received flits waiting to be drained.
func (d *Direction) RxLen() int { return len(d.rxQueue) }

// Send enqueues a flit for transmission if credit is available.
// The flit's Seq field is assigned by the link.
func (d *Direction) Send(f Flit, now uint64) error {
	if d.credits <= 0 {
		return ErrNoCredit
	}
	f.Seq = d.nextSeq
	d.nextSeq++
	fr := FrameFromFlit(f)
	if d.inject != nil {
		if bit := d.inject(d.stats.TxOK, fr); bit >= 0 {
			fr.Corrupt(bit)
		}
	}
	d.credits--
	d.stats.TxOK++
	d.inFlight = append(d.inFlight, timedFrame{frame: fr, deliverAt: now + d.latency})
	return nil
}

// Drain delivers one received flit to the local node domain.
// It returns the flit and true when a flit is available. Draining returns a
// credit to the sender (v0 policy for accepted/delivered flits).
func (d *Direction) Drain() (Flit, bool) {
	if len(d.rxQueue) == 0 {
		return Flit{}, false
	}
	f := d.rxQueue[0]
	d.rxQueue = d.rxQueue[1:]
	d.creditPool++
	return f, true
}

// Tick advances the wire by one tick, delivering frames/credits whose time has
// arrived. Call Tick for each tick value in monotonic order (0,1,2,...), after
// issuing any Send calls for that tick.
func (d *Direction) Tick(now uint64) {
	// deliver frames
	keep := d.inFlight[:0]
	for _, it := range d.inFlight {
		if it.deliverAt > now {
			keep = append(keep, it)
			continue
		}
		d.receive(it.frame)
	}
	d.inFlight = keep

	// schedule credit returns
	for d.creditPool > 0 {
		d.creditInFlight = append(d.creditInFlight, timedCredit{deliverAt: now + d.latency})
		d.creditPool--
	}

	// deliver credits
	keepC := d.creditInFlight[:0]
	for _, c := range d.creditInFlight {
		if c.deliverAt > now {
			keepC = append(keepC, c)
			continue
		}
		if d.credits < d.creditMax {
			d.credits++
		}
	}
	d.creditInFlight = keepC
}

func (d *Direction) receive(fr Frame) {
	if CRC16CCITTFalse(fr.Bytes[:]) != fr.CRC {
		d.stats.CRCErr++
		d.stats.Dropped++
		// v0 policy: drop, do not return credit until reset.
		return
	}
	if len(d.rxQueue) >= d.creditMax {
		d.stats.Overflow++
		d.stats.Dropped++
		// Credit accounting violation; do not return credit.
		return
	}
	flit := fr.Flit()
	if d.hasExpect && flit.Seq != d.expectSeq {
		d.stats.SeqErr++
		// Continue delivering; sequence gap is surfaced via counter.
	}
	d.expectSeq = flit.Seq + 1
	d.hasExpect = true
	d.rxQueue = append(d.rxQueue, flit)
	d.stats.RxOK++
}

// TwoNodeLink is a deterministic 2-node duplex link (A<->B).
type TwoNodeLink struct {
	AtoB *Direction
	BtoA *Direction
	now  uint64
}

// TwoNodeConfig configures a 2-node duplex link.
type TwoNodeConfig struct {
	Credits    int
	Latency    uint64
	InjectAtoB BitInjector
	InjectBtoA BitInjector
}

// NewTwoNodeLink creates a 2-node duplex link.
func NewTwoNodeLink(cfg TwoNodeConfig) *TwoNodeLink {
	credits := cfg.Credits
	if credits <= 0 {
		credits = DefaultCredits
	}
	return &TwoNodeLink{
		AtoB: NewDirection(DirectionConfig{Name: "A->B", Credits: credits, Latency: cfg.Latency, Inject: cfg.InjectAtoB}),
		BtoA: NewDirection(DirectionConfig{Name: "B->A", Credits: credits, Latency: cfg.Latency, Inject: cfg.InjectBtoA}),
		now:  0,
	}
}

// Now returns the current simulation tick.
func (l *TwoNodeLink) Now() uint64 { return l.now }

// Step advances both directions by one tick.
func (l *TwoNodeLink) Step() {
	l.AtoB.Tick(l.now)
	l.BtoA.Tick(l.now)
	l.now++
}

// RunSteps advances the simulation by n ticks.
func (l *TwoNodeLink) RunSteps(n int) {
	for i := 0; i < n; i++ {
		l.Step()
	}
}
