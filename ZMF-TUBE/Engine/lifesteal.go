package zmfengine

import (
	"encoding/json"
	"os"
	"sync"
)

// Lifesteal rules. One heart is 2 health points. Killing another player takes one heart from the victim
// and gives it to the killer. A player who reaches zero hearts is eliminated until somebody revives them.
const (
	StartHearts  = 10
	MaxHearts    = 20
	ReviveHearts = 3
)

type heartState struct {
	Hearts     map[string]int  `json:"hearts"`
	Eliminated map[string]bool `json:"eliminated"`
	Kills      map[string]int  `json:"kills"`
	Deaths     map[string]int  `json:"deaths"`
}

// Hearts is the persistent, server-side heart ledger for one SMP season.
type Hearts struct {
	mu   sync.Mutex
	path string
	s    heartState
}

func newHearts(path string) *Hearts {
	h := &Hearts{path: path, s: heartState{Hearts: map[string]int{}, Eliminated: map[string]bool{}, Kills: map[string]int{}, Deaths: map[string]int{}}}
	if data, err := os.ReadFile(path); err == nil {
		var s heartState
		if json.Unmarshal(data, &s) == nil && s.Hearts != nil {
			if s.Eliminated == nil {
				s.Eliminated = map[string]bool{}
			}
			if s.Kills == nil {
				s.Kills = map[string]int{}
			}
			if s.Deaths == nil {
				s.Deaths = map[string]int{}
			}
			h.s = s
		}
	}
	return h
}

func (h *Hearts) saveLocked() {
	if h.path == "" {
		return
	}
	if data, err := json.Marshal(h.s); err == nil {
		tmp := h.path + ".tmp"
		if os.WriteFile(tmp, data, 0o600) == nil {
			_ = os.Rename(tmp, h.path)
		}
	}
}

func (h *Hearts) getLocked(name string) int {
	v, ok := h.s.Hearts[name]
	if !ok {
		v = StartHearts
		h.s.Hearts[name] = v
	}
	return v
}

// Of returns a player's hearts, registering them with the starting amount the first time.
func (h *Hearts) Of(name string) int {
	h.mu.Lock()
	defer h.mu.Unlock()
	return h.getLocked(name)
}

func (h *Hearts) IsEliminated(name string) bool {
	h.mu.Lock()
	defer h.mu.Unlock()
	return h.s.Eliminated[name]
}

// Kill applies a player kill. The victim always loses a heart; the killer gains it unless already at the cap.
func (h *Hearts) Kill(killer, victim string) (killerHearts, victimHearts int, eliminated bool) {
	h.mu.Lock()
	defer h.mu.Unlock()
	k, v := h.getLocked(killer), h.getLocked(victim)
	if killer == victim || h.s.Eliminated[victim] {
		return k, v, h.s.Eliminated[victim]
	}
	v--
	if k < MaxHearts {
		k++
	}
	h.s.Hearts[killer], h.s.Hearts[victim] = k, v
	h.s.Kills[killer]++
	h.s.Deaths[victim]++
	if v <= 0 {
		h.s.Eliminated[victim] = true
		eliminated = true
	}
	h.saveLocked()
	return k, v, eliminated
}

// NaturalDeath records a death that no player caused. No hearts move.
func (h *Hearts) NaturalDeath(victim string) {
	h.mu.Lock()
	defer h.mu.Unlock()
	h.getLocked(victim)
	h.s.Deaths[victim]++
	h.saveLocked()
}

// Revive brings an eliminated player back. If `by` names a living player, that player pays one heart for it
// and cannot revive when they only have one heart left. An empty `by` is an admin/event revive.
func (h *Hearts) Revive(target, by string) bool {
	h.mu.Lock()
	defer h.mu.Unlock()
	if !h.s.Eliminated[target] {
		return false
	}
	if by != "" {
		b := h.getLocked(by)
		if h.s.Eliminated[by] || b <= 1 || by == target {
			return false
		}
		h.s.Hearts[by] = b - 1
	}
	h.s.Hearts[target] = ReviveHearts
	delete(h.s.Eliminated, target)
	h.saveLocked()
	return true
}

func (h *Hearts) snapshot() heartState {
	h.mu.Lock()
	defer h.mu.Unlock()
	out := heartState{Hearts: map[string]int{}, Eliminated: map[string]bool{}, Kills: map[string]int{}, Deaths: map[string]int{}}
	for k, v := range h.s.Hearts {
		out.Hearts[k] = v
	}
	for k, v := range h.s.Eliminated {
		out.Eliminated[k] = v
	}
	for k, v := range h.s.Kills {
		out.Kills[k] = v
	}
	for k, v := range h.s.Deaths {
		out.Deaths[k] = v
	}
	return out
}
