package zmfengine

import (
	"bufio"
	"encoding/json"
	"os"
	"path/filepath"
	"sync"
	"time"
)

// Frame is one line of a gameplay recording. Recordings hold what actually happened in the world from one
// player's point of view: where they stood and looked, and what they did. A renderer can replay them later.
type Frame struct {
	T      int64   `json:"t"` // milliseconds since the recording started
	Kind   string  `json:"k"` // pose, break, place, attack, hurt, death, respawn, chat, pickup
	X      float64 `json:"x"`
	Y      float64 `json:"y"`
	Z      float64 `json:"z"`
	Yaw    float64 `json:"yaw"`
	Pitch  float64 `json:"pitch"`
	Health float64 `json:"hp"`
	Target string  `json:"target,omitempty"` // other player, block name or item
	Text   string  `json:"text,omitempty"`
	BX     int     `json:"bx,omitempty"`
	BY     int     `json:"by,omitempty"`
	BZ     int     `json:"bz,omitempty"`
	Amount float64 `json:"amt,omitempty"`
}

type track struct {
	f     *os.File
	w     *bufio.Writer
	count int
}

// Recorder writes one JSON-lines file per player and flushes regularly so a crash loses at most a few seconds.
type Recorder struct {
	mu     sync.Mutex
	dir    string
	start  time.Time
	tracks map[string]*track
	limit  int
}

func newRecorder(dir string, maxTracks int) *Recorder {
	_ = os.MkdirAll(dir, 0o700)
	return &Recorder{dir: dir, start: time.Now(), tracks: map[string]*track{}, limit: maxTracks}
}

// Begin starts recording a player. It returns false when the simultaneous recording limit is reached.
func (r *Recorder) Begin(name string) bool {
	r.mu.Lock()
	defer r.mu.Unlock()
	if _, ok := r.tracks[name]; ok {
		return true
	}
	if r.limit > 0 && len(r.tracks) >= r.limit {
		return false
	}
	f, err := os.OpenFile(filepath.Join(r.dir, name+".jsonl"), os.O_CREATE|os.O_WRONLY|os.O_APPEND, 0o600)
	if err != nil {
		return false
	}
	r.tracks[name] = &track{f: f, w: bufio.NewWriterSize(f, 32*1024)}
	return true
}

func (r *Recorder) End(name string) {
	r.mu.Lock()
	defer r.mu.Unlock()
	if t, ok := r.tracks[name]; ok {
		_ = t.w.Flush()
		_ = t.f.Close()
		delete(r.tracks, name)
	}
}

func (r *Recorder) Recording(name string) bool {
	r.mu.Lock()
	defer r.mu.Unlock()
	_, ok := r.tracks[name]
	return ok
}

func (r *Recorder) Add(name string, fr Frame) {
	r.mu.Lock()
	defer r.mu.Unlock()
	t, ok := r.tracks[name]
	if !ok {
		return
	}
	fr.T = time.Since(r.start).Milliseconds()
	if data, err := json.Marshal(fr); err == nil {
		_, _ = t.w.Write(data)
		_ = t.w.WriteByte('\n')
		t.count++
	}
}

// Checkpoint flushes every recording to disk.
func (r *Recorder) Checkpoint() {
	r.mu.Lock()
	defer r.mu.Unlock()
	for _, t := range r.tracks {
		_ = t.w.Flush()
	}
}

func (r *Recorder) Close() {
	r.mu.Lock()
	defer r.mu.Unlock()
	for name, t := range r.tracks {
		_ = t.w.Flush()
		_ = t.f.Close()
		delete(r.tracks, name)
	}
}

func (r *Recorder) counts() map[string]int {
	r.mu.Lock()
	defer r.mu.Unlock()
	out := map[string]int{}
	for n, t := range r.tracks {
		out[n] = t.count
	}
	return out
}
