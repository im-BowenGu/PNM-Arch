package bms

type NodeState string

const (
	StateDiscovered NodeState = "DISCOVERED"
	StateManaged    NodeState = "MANAGED"
	StateProgrammed NodeState = "PROGRAMMED"
	StateRouted     NodeState = "ROUTED"
	StateReady      NodeState = "READY"
	StateFault      NodeState = "FAULT"
	StateRecovery   NodeState = "RECOVERY"
)

type Node struct {
	State          NodeState
	LoadedHash     [32]byte
	VerifiedHash   [32]byte
	ActiveHash     [32]byte
	RouteInstalled bool
}

func NewNode() *Node { return &Node{State: StateDiscovered} }

func (n *Node) Hello() error {
	if n.State == StateFault {
		return ErrBadState
	}
	n.State = StateManaged
	return nil
}

func (n *Node) Load(hash [32]byte) error {
	if n.State != StateManaged && n.State != StateProgrammed && n.State != StateRouted && n.State != StateReady && n.State != StateRecovery {
		return ErrBadState
	}
	n.LoadedHash = hash
	n.VerifiedHash = [32]byte{}
	n.State = StateManaged
	n.RouteInstalled = false
	return nil
}

func (n *Node) Verify(hash [32]byte) error {
	if n.State != StateManaged {
		return ErrBadState
	}
	if n.LoadedHash != hash {
		n.State = StateFault
		return ErrHashMismatch
	}
	n.VerifiedHash = hash
	return nil
}

func (n *Node) Activate() error {
	if n.State != StateManaged || n.VerifiedHash == ([32]byte{}) || n.VerifiedHash != n.LoadedHash {
		return ErrBadState
	}
	n.ActiveHash = n.VerifiedHash
	n.State = StateProgrammed
	return nil
}

func (n *Node) ProgramRoute() error {
	if n.State != StateProgrammed && n.State != StateRouted && n.State != StateReady {
		return ErrBadState
	}
	n.RouteInstalled = true
	n.State = StateRouted
	return nil
}

func (n *Node) MarkReady() error {
	if n.State != StateRouted || !n.RouteInstalled {
		return ErrBadState
	}
	n.State = StateReady
	return nil
}

func (n *Node) Fault() {
	n.State = StateFault
}

func (n *Node) Recover() error {
	if n.State != StateFault {
		return ErrBadState
	}
	n.State = StateRecovery
	return nil
}

var ErrBadState = &StateError{"bad state"}
var ErrHashMismatch = &StateError{"hash mismatch"}

type StateError struct{ msg string }

func (e *StateError) Error() string { return e.msg }
