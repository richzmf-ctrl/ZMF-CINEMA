// Package zmfengine is the ZMF TUBE Minecraft engine: a real Minecraft: Bedrock Edition compatible world
// (built on the open-source Dragonfly server) with headless AI players that act inside it, server-enforced
// Lifesteal rules, and per-player gameplay recordings. It is written to be embedded in the iOS app.
package zmfengine

import (
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"log/slog"
	"os"
	"path/filepath"
	"sort"
	"strings"
	"sync"
	"time"

	"github.com/df-mc/dragonfly/server"
	"github.com/df-mc/dragonfly/server/block/cube"
	"github.com/df-mc/dragonfly/server/entity"
	"github.com/df-mc/dragonfly/server/item"
	"github.com/df-mc/dragonfly/server/player"
	"github.com/df-mc/dragonfly/server/world"
	"github.com/go-gl/mathgl/mgl64"
	"github.com/google/uuid"
	"github.com/sandertv/gophertunnel/minecraft/protocol"
)

// Capacity targets for this version. They are limits the engine enforces, not performance promises:
// what an iPhone can sustain has to be measured on the device.
const (
	MaxAIPlayers  = 10
	MaxRecordings = 6
	tickInterval  = 200 * time.Millisecond
	respawnDelay  = 3 * time.Second
)

// Event is something that happened on the server, for the app to show or react to.
type Event struct {
	Time   int64  `json:"time"` // unix milliseconds
	Kind   string `json:"kind"` // join, leave, kill, death, eliminated, revive, chat, respawn
	Player string `json:"player"`
	Other  string `json:"other,omitempty"`
	Text   string `json:"text,omitempty"`
	Hearts int    `json:"hearts,omitempty"`
}

type Engine struct {
	srv     *server.Server
	w       *world.World
	hearts  *Hearts
	rec     *Recorder
	dataDir string

	mu     sync.Mutex
	agents map[string]*agent
	events []Event

	stop    chan struct{}
	stopped sync.WaitGroup
	ticking sync.WaitGroup
	once    sync.Once
}

// Start opens (or creates) the season's world in dataDir and starts the engine. listenAddr is the address
// real Minecraft: Bedrock clients can join on, for example "0.0.0.0:19132"; leave it empty for no network.
func Start(dataDir string, listenAddr string) (*Engine, error) {
	if dataDir == "" {
		return nil, errors.New("data directory is required")
	}
	if err := os.MkdirAll(dataDir, 0o700); err != nil {
		return nil, err
	}
	log := slog.New(slog.NewTextHandler(io.Discard, nil))
	uc := server.DefaultConfig()
	uc.Server.Name = "ZMF Lifesteal SMP — Season 1"
	uc.Server.AuthEnabled = false
	uc.World.SaveData = true
	uc.World.Folder = filepath.Join(dataDir, "world")
	uc.Players.SaveData = true
	uc.Players.Folder = filepath.Join(dataDir, "players")
	uc.Players.MaxCount = 30
	uc.Resources.AutoBuildPack = false
	uc.Resources.Folder = filepath.Join(dataDir, "resources")
	if listenAddr != "" {
		uc.Network.Address = listenAddr
	}
	conf, err := uc.Config(log)
	if err != nil {
		return nil, fmt.Errorf("configure server: %w", err)
	}
	terrain := NewTerrain(20260101)
	fallback := conf.Generator
	conf.Generator = func(dim world.Dimension) world.Generator {
		if dim == world.Overworld {
			return terrain
		}
		if fallback != nil {
			return fallback(dim)
		}
		return world.NopGenerator{}
	}
	if listenAddr == "" {
		conf.Listeners = nil
	}
	srv := conf.New()
	e := &Engine{
		srv:     srv,
		w:       srv.World(),
		hearts:  newHearts(filepath.Join(dataDir, "lifesteal.json")),
		rec:     newRecorder(filepath.Join(dataDir, "replays", time.Now().UTC().Format("20060102-150405")), MaxRecordings),
		dataDir: dataDir,
		agents:  map[string]*agent{},
		stop:    make(chan struct{}),
	}
	srv.Listen()
	e.stopped.Add(1)
	e.ticking.Add(1)
	go e.acceptLoop()
	go e.tickLoop()
	return e, nil
}

// Stop saves everything and shuts the engine down. It is safe to call more than once.
func (e *Engine) Stop() {
	e.once.Do(func() {
		close(e.stop)
		e.ticking.Wait()
		// Headless players must leave before the world closes: the world would otherwise try to
		// disconnect them like network clients.
		e.mu.Lock()
		list := make([]*agent, 0, len(e.agents))
		for _, a := range e.agents {
			list = append(list, a)
		}
		e.agents = map[string]*agent{}
		e.mu.Unlock()
		for _, a := range list {
			a.despawn()
		}
		e.rec.Close()
		_ = e.srv.Close()
		e.stopped.Wait()
	})
}

func (e *Engine) emit(ev Event) {
	ev.Time = time.Now().UnixMilli()
	e.mu.Lock()
	e.events = append(e.events, ev)
	if len(e.events) > 2000 {
		e.events = e.events[len(e.events)-2000:]
	}
	e.mu.Unlock()
}

// DrainEvents returns the events since the last call as a JSON array and clears them.
func (e *Engine) DrainEvents() string {
	e.mu.Lock()
	evs := e.events
	e.events = nil
	e.mu.Unlock()
	if evs == nil {
		return "[]"
	}
	data, _ := json.Marshal(evs)
	return string(data)
}

// Snapshot returns the current season state as JSON: every known player's hearts, kills, deaths and status.
func (e *Engine) Snapshot() string {
	type row struct {
		Name       string `json:"name"`
		Hearts     int    `json:"hearts"`
		Kills      int    `json:"kills"`
		Deaths     int    `json:"deaths"`
		Eliminated bool   `json:"eliminated"`
		Online     bool   `json:"online"`
		AI         bool   `json:"ai"`
		Recording  bool   `json:"recording"`
		Frames     int    `json:"frames"`
	}
	s := e.hearts.snapshot()
	counts := e.rec.counts()
	e.mu.Lock()
	online := map[string]bool{}
	for n := range e.agents {
		online[n] = true
	}
	e.mu.Unlock()
	rows := make([]row, 0, len(s.Hearts))
	for name, h := range s.Hearts {
		_, recording := counts[name]
		rows = append(rows, row{Name: name, Hearts: h, Kills: s.Kills[name], Deaths: s.Deaths[name], Eliminated: s.Eliminated[name],
			Online: online[name], AI: online[name], Recording: recording, Frames: counts[name]})
	}
	sort.Slice(rows, func(i, j int) bool { return rows[i].Name < rows[j].Name })
	data, _ := json.Marshal(rows)
	return string(data)
}

func (e *Engine) spawnPoint(tx *world.Tx, i int) mgl64.Vec3 {
	sp := e.w.Spawn()
	// Spread players on a ring around spawn so they do not start inside each other.
	ring := [][2]int{{0, 0}, {6, 0}, {-6, 0}, {0, 6}, {0, -6}, {5, 5}, {-5, 5}, {5, -5}, {-5, -5}, {9, 0}, {-9, 0}, {0, 9}}
	o := ring[i%len(ring)]
	x, z := sp.X()+o[0], sp.Z()+o[1]
	return mgl64.Vec3{float64(x) + 0.5, float64(tx.HighestBlock(x, z) + 1), float64(z) + 0.5}
}

// AddAIPlayer puts a headless AI player into the world. aggression is 0...1: how readily it picks fights.
func (e *Engine) AddAIPlayer(name string, aggression float64) error {
	if name == "" {
		return errors.New("player name is required")
	}
	if e.hearts.IsEliminated(name) {
		return fmt.Errorf("%s is eliminated this season and must be revived first", name)
	}
	e.mu.Lock()
	if _, ok := e.agents[name]; ok {
		e.mu.Unlock()
		return fmt.Errorf("%s is already online", name)
	}
	if len(e.agents) >= MaxAIPlayers {
		e.mu.Unlock()
		return fmt.Errorf("the limit of %d AI players online at once is reached", MaxAIPlayers)
	}
	a := newAgent(e, name, aggression, len(e.agents))
	e.agents[name] = a
	e.mu.Unlock()

	e.hearts.Of(name)
	a.spawn()
	e.emit(Event{Kind: "join", Player: name, Hearts: e.hearts.Of(name)})
	return nil
}

// RemoveAIPlayer takes an AI player offline. Its hearts and history stay in the season.
func (e *Engine) RemoveAIPlayer(name string) {
	e.mu.Lock()
	a, ok := e.agents[name]
	delete(e.agents, name)
	e.mu.Unlock()
	if !ok {
		return
	}
	e.rec.End(name)
	a.despawn()
	e.emit(Event{Kind: "leave", Player: name})
}

// StartRecording begins a POV recording for a player. It fails when MaxRecordings are already running.
func (e *Engine) StartRecording(name string) error {
	if !e.rec.Begin(name) {
		return fmt.Errorf("the limit of %d recordings at once is reached", MaxRecordings)
	}
	return nil
}

func (e *Engine) StopRecording(name string) { e.rec.End(name) }

// Revive brings an eliminated player back into the season. `by` may name a living player who pays a heart.
func (e *Engine) Revive(target, by string) bool {
	if !e.hearts.Revive(target, by) {
		return false
	}
	e.emit(Event{Kind: "revive", Player: target, Other: by, Hearts: e.hearts.Of(target)})
	if by != "" {
		e.applyMaxHealth(by)
	}
	return true
}

// applyMaxHealth makes an online player's health bar match the heart ledger.
func (e *Engine) applyMaxHealth(name string) {
	hp := float64(e.hearts.Of(name) * 2)
	if h, ok := e.srv.PlayerByName(name); ok {
		h.Do(func(tx *world.Tx, ent world.Entity) {
			if p, ok := ent.(*player.Player); ok {
				p.SetMaxHealth(hp)
			}
		})
		return
	}
	e.mu.Lock()
	a := e.agents[name]
	e.mu.Unlock()
	if a != nil {
		a.do(func(tx *world.Tx, p *player.Player) { p.SetMaxHealth(hp) })
	}
}

// acceptLoop welcomes real Minecraft clients that join over the network and puts them under the same rules.
func (e *Engine) acceptLoop() {
	defer e.stopped.Done()
	for p := range e.srv.Accept() {
		name := p.Name()
		if e.hearts.IsEliminated(name) {
			p.Disconnect("You were eliminated from the ZMF Lifesteal SMP this season. Another player has to revive you.")
			continue
		}
		p.SetMaxHealth(float64(e.hearts.Of(name) * 2))
		p.Handle(&rules{e: e, name: name})
		e.emit(Event{Kind: "join", Player: name, Hearts: e.hearts.Of(name)})
	}
}

func (e *Engine) tickLoop() {
	defer e.ticking.Done()
	t := time.NewTicker(tickInterval)
	defer t.Stop()
	n := 0
	for {
		select {
		case <-e.stop:
			return
		case <-t.C:
		}
		n++
		e.mu.Lock()
		list := make([]*agent, 0, len(e.agents))
		for _, a := range e.agents {
			list = append(list, a)
		}
		e.mu.Unlock()
		for _, a := range list {
			a.tick()
		}
		if n%25 == 0 { // every 5 seconds
			e.rec.Checkpoint()
		}
	}
}

// rules is the handler every player gets: it enforces Lifesteal and feeds the recorder.
type rules struct {
	player.NopHandler
	e     *Engine
	name  string
	agent *agent
}

func (r *rules) frame(p *player.Player, kind string) Frame {
	pos, rot := p.Position(), p.Rotation()
	return Frame{Kind: kind, X: pos.X(), Y: pos.Y(), Z: pos.Z(), Yaw: rot.Yaw(), Pitch: rot.Pitch(), Health: p.Health()}
}

func (r *rules) HandleDeath(p *player.Player, src world.DamageSource, keepInv *bool) {
	e := r.e
	fr := r.frame(p, "death")
	killerName := ""
	if a, ok := src.(entity.AttackDamageSource); ok {
		if killer, ok := a.Attacker.(*player.Player); ok && killer.Name() != r.name {
			killerName = killer.Name()
			kh, vh, eliminated := e.hearts.Kill(killerName, r.name)
			killer.SetMaxHealth(float64(kh * 2))
			if vh > 0 {
				p.SetMaxHealth(float64(vh * 2))
			}
			e.emit(Event{Kind: "kill", Player: killerName, Other: r.name, Hearts: kh})
			e.rec.Add(killerName, Frame{Kind: "kill", X: killer.Position().X(), Y: killer.Position().Y(), Z: killer.Position().Z(),
				Yaw: killer.Rotation().Yaw(), Pitch: killer.Rotation().Pitch(), Health: killer.Health(), Target: r.name})
			if eliminated {
				e.emit(Event{Kind: "eliminated", Player: r.name, Other: killerName})
			}
		}
	}
	if killerName == "" {
		e.hearts.NaturalDeath(r.name)
	}
	fr.Target = killerName
	e.rec.Add(r.name, fr)
	cause := ""
	if killerName == "" {
		cause = strings.TrimPrefix(strings.TrimPrefix(fmt.Sprintf("%T", src), "entity."), "block.")
	}
	e.emit(Event{Kind: "death", Player: r.name, Other: killerName, Text: cause, Hearts: e.hearts.Of(r.name)})
	if r.agent != nil {
		r.agent.markDead()
	} else if e.hearts.IsEliminated(r.name) {
		h := p.H()
		h.DoAfter(2*time.Second, func(tx *world.Tx, ent world.Entity) {
			if q, ok := ent.(*player.Player); ok {
				q.Disconnect("You lost your last heart. You are eliminated until another player revives you.")
			}
		})
	}
}

func (r *rules) HandleHurt(ctx *player.Context, damage *float64, immune bool, attackImmunity *time.Duration, src world.DamageSource) {
	if _, fall := src.(entity.FallDamageSource); fall && r.agent != nil {
		// AI players walk by stepping along the ground and never really fall; without a game client the
		// server would otherwise add up those steps into bogus fall damage.
		ctx.Cancel()
		return
	}
	if immune {
		return
	}
	p := ctx.Player()
	fr := r.frame(p, "hurt")
	fr.Amount = *damage
	if a, ok := src.(entity.AttackDamageSource); ok {
		if attacker, ok := a.Attacker.(*player.Player); ok {
			fr.Target = attacker.Name()
			if r.agent != nil {
				r.agent.provokedBy(attacker.Name())
			}
		}
	}
	r.e.rec.Add(r.name, fr)
}

func (r *rules) HandleAttackEntity(ctx *player.Context, ent world.Entity, force, height *float64, critical *bool) {
	fr := r.frame(ctx.Player(), "attack")
	if q, ok := ent.(*player.Player); ok {
		fr.Target = q.Name()
	}
	r.e.rec.Add(r.name, fr)
}

func (r *rules) HandleBlockBreak(ctx *player.Context, pos cube.Pos, drops *[]item.Stack, xp *int) {
	p := ctx.Player()
	fr := r.frame(p, "break")
	fr.BX, fr.BY, fr.BZ = pos.X(), pos.Y(), pos.Z()
	if name, _ := p.Tx().Block(pos).EncodeBlock(); name != "" {
		fr.Target = name
	}
	r.e.rec.Add(r.name, fr)
	if r.agent != nil {
		// A client-less player cannot walk-collect reliably, so its drops go straight into its inventory.
		for _, d := range *drops {
			if n, _ := p.Inventory().AddItem(d); n > 0 {
				pk := r.frame(p, "pickup")
				pk.Target, _ = d.Item().EncodeItem()
				pk.Amount = float64(n)
				r.e.rec.Add(r.name, pk)
			}
		}
		*drops = nil
	}
}

func (r *rules) HandleBlockPlace(ctx *player.Context, pos cube.Pos, b world.Block) {
	fr := r.frame(ctx.Player(), "place")
	fr.BX, fr.BY, fr.BZ = pos.X(), pos.Y(), pos.Z()
	fr.Target, _ = b.EncodeBlock()
	r.e.rec.Add(r.name, fr)
}

func (r *rules) HandleItemPickup(ctx *player.Context, i *item.Stack) {
	fr := r.frame(ctx.Player(), "pickup")
	fr.Target, _ = i.Item().EncodeItem()
	fr.Amount = float64(i.Count())
	r.e.rec.Add(r.name, fr)
}

func (r *rules) HandleChat(ctx *player.Context, message *string) {
	fr := r.frame(ctx.Player(), "chat")
	fr.Text = *message
	r.e.rec.Add(r.name, fr)
	r.e.emit(Event{Kind: "chat", Player: r.name, Text: *message})
}

func (r *rules) HandleMove(ctx *player.Context, newPos mgl64.Vec3, newRot cube.Rotation) {
	if r.agent != nil {
		return // AI players are sampled once per engine tick instead
	}
	p := ctx.Player()
	r.e.rec.Add(r.name, Frame{Kind: "pose", X: newPos.X(), Y: newPos.Y(), Z: newPos.Z(), Yaw: newRot.Yaw(), Pitch: newRot.Pitch(), Health: p.Health()})
}

func (r *rules) HandleQuit(p *player.Player) {
	if r.agent == nil {
		r.e.rec.End(r.name)
		r.e.emit(Event{Kind: "leave", Player: r.name})
	}
}

// playerConfig builds the spawn configuration for a headless player with the hearts the ledger says.
func (e *Engine) playerConfig(name string, pos mgl64.Vec3) player.Config {
	hp := float64(e.hearts.Of(name) * 2)
	return player.Config{Name: name, GameMode: world.GameModeSurvival, Position: pos, Health: hp, MaxHealth: hp}
}

func stableID(name string) uuid.UUID { return uuid.NewSHA1(uuid.NameSpaceOID, []byte("zmf-ai:"+name)) }

// BedrockVersion is the Minecraft: Bedrock Edition version this engine speaks.
func BedrockVersion() string { return protocol.CurrentVersion }
