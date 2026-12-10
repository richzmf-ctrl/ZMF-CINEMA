package zmfengine

import (
	"hash/fnv"
	"math"
	"math/rand"
	"sync"
	"time"

	"github.com/df-mc/dragonfly/server/block"
	"github.com/df-mc/dragonfly/server/block/cube"
	"github.com/df-mc/dragonfly/server/player"
	"github.com/df-mc/dragonfly/server/world"
	"github.com/go-gl/mathgl/mgl64"
)

// agent is one headless AI player. It is a real player entity in the world with no network connection:
// everything it does goes through the same server code a human player's actions go through.
//
// This first version uses a small utility AI for moment-to-moment play (flee, fight, dig, wander) and simple
// surface walking. Crafting, building, pathfinding around obstacles and language-model planning come later.
const loaderRadius = 3

type agent struct {
	e          *Engine
	name       string
	aggression float64
	index      int
	rng        *rand.Rand

	mu         sync.Mutex
	handle     *world.EntityHandle
	loader     *world.Loader // keeps the chunks around a client-less player loaded
	dead       bool
	deadAt     time.Time
	provoker   string
	provokedAt time.Time

	// touched only inside world transactions
	heading    float64
	lastAttack time.Time
	lastDig    time.Time
	turnAt     time.Time
}

func newAgent(e *Engine, name string, aggression float64, index int) *agent {
	h := fnv.New64a()
	_, _ = h.Write([]byte(name))
	rng := rand.New(rand.NewSource(int64(h.Sum64())))
	return &agent{e: e, name: name, aggression: math.Max(0, math.Min(1, aggression)), index: index, rng: rng, heading: rng.Float64() * 2 * math.Pi}
}

func (a *agent) spawn() {
	w := a.e.w
	<-w.Do(func(tx *world.Tx) {
		pos := a.e.spawnPoint(tx, a.index)
		loader := world.NewLoader(loaderRadius, w, world.NopViewer{})
		loader.Move(tx, pos)
		loader.Load(tx, (2*loaderRadius+1)*(2*loaderRadius+1))
		h := world.EntitySpawnOpts{Position: pos, ID: stableID(a.name)}.New(player.Type, a.e.playerConfig(a.name, pos))
		p := tx.AddEntity(h).(*player.Player)
		p.Handle(&rules{e: a.e, name: a.name, agent: a})
		a.mu.Lock()
		a.handle = h
		a.loader = loader
		a.dead = false
		a.mu.Unlock()
	}).Done()
}

func (a *agent) despawn() {
	a.mu.Lock()
	h, loader := a.handle, a.loader
	a.handle, a.loader = nil, nil
	a.mu.Unlock()
	if h == nil {
		return
	}
	<-h.Do(func(tx *world.Tx, ent world.Entity) {
		tx.RemoveEntity(ent)
		if loader != nil {
			loader.Close(tx)
		}
	}).Done()
	_ = h.Close()
}

func (a *agent) markDead() {
	a.mu.Lock()
	a.dead = true
	a.deadAt = time.Now()
	a.mu.Unlock()
}

func (a *agent) provokedBy(name string) {
	a.mu.Lock()
	a.provoker = name
	a.provokedAt = time.Now()
	a.mu.Unlock()
}

// do runs f with the agent's live player inside a world transaction.
func (a *agent) do(f func(tx *world.Tx, p *player.Player)) {
	a.mu.Lock()
	h := a.handle
	a.mu.Unlock()
	if h == nil {
		return
	}
	h.Do(func(tx *world.Tx, ent world.Entity) {
		if p, ok := ent.(*player.Player); ok {
			f(tx, p)
		}
	})
}

// tick is called by the engine a few times per second, outside any transaction.
func (a *agent) tick() {
	a.mu.Lock()
	dead, deadAt := a.dead, a.deadAt
	a.mu.Unlock()
	if dead {
		if time.Since(deadAt) < respawnDelay {
			return
		}
		// Headless players cannot use the client respawn flow, so the dead body is replaced by a fresh one.
		a.despawn()
		if a.e.hearts.IsEliminated(a.name) {
			a.e.mu.Lock()
			delete(a.e.agents, a.name)
			a.e.mu.Unlock()
			a.e.rec.End(a.name)
			a.e.emit(Event{Kind: "leave", Player: a.name, Text: "eliminated"})
			return
		}
		a.spawn()
		a.e.emit(Event{Kind: "respawn", Player: a.name, Hearts: a.e.hearts.Of(a.name)})
		a.do(func(tx *world.Tx, p *player.Player) {
			pos := p.Position()
			a.e.rec.Add(a.name, Frame{Kind: "respawn", X: pos.X(), Y: pos.Y(), Z: pos.Z(), Health: p.Health()})
		})
		return
	}
	a.do(a.think)
}

func horizontal(v mgl64.Vec3) mgl64.Vec3 { return mgl64.Vec3{v.X(), 0, v.Z()} }

// think decides and performs one small action. It runs inside the world transaction.
func (a *agent) think(tx *world.Tx, p *player.Player) {
	if p.Dead() {
		return
	}
	now := time.Now()
	pos := p.Position()
	a.mu.Lock()
	loader := a.loader
	a.mu.Unlock()
	if loader != nil {
		loader.Move(tx, pos)
		loader.Load(tx, 4)
	}

	// Perceive: nearest living player.
	var target *player.Player
	best := math.MaxFloat64
	var provoker *player.Player
	a.mu.Lock()
	provName, provAt := a.provoker, a.provokedAt
	a.mu.Unlock()
	for ent := range tx.Entities() {
		q, ok := ent.(*player.Player)
		if !ok || q == p || q.Dead() || q.Name() == a.name {
			continue
		}
		d := horizontal(q.Position().Sub(pos)).Len()
		if d < best {
			best, target = d, q
		}
		if q.Name() == provName && now.Sub(provAt) < 20*time.Second {
			provoker = q
		}
	}

	lowHealth := p.Health() <= math.Max(4, p.MaxHealth()*0.3)
	switch {
	case lowHealth && target != nil && best < 10:
		// Flee: run directly away from the nearest player.
		away := horizontal(pos.Sub(target.Position()))
		a.walk(tx, p, away, 0.9)
	case provoker != nil:
		a.fight(tx, p, provoker, now)
	case target != nil && best < 18 && a.aggression >= 0.5:
		a.fight(tx, p, target, now)
	case now.Sub(a.lastDig) > 4*time.Second && a.rng.Float64() < 0.25:
		a.dig(tx, p, now)
	default:
		if now.After(a.turnAt) {
			a.heading += (a.rng.Float64() - 0.5) * 1.6
			a.turnAt = now.Add(time.Duration(2+a.rng.Intn(4)) * time.Second)
		}
		a.walk(tx, p, mgl64.Vec3{-math.Sin(a.heading), 0, math.Cos(a.heading)}, 0.5)
	}

	np, rot := p.Position(), p.Rotation()
	a.e.rec.Add(a.name, Frame{Kind: "pose", X: np.X(), Y: np.Y(), Z: np.Z(), Yaw: rot.Yaw(), Pitch: rot.Pitch(), Health: p.Health()})
}

func (a *agent) fight(tx *world.Tx, p, target *player.Player, now time.Time) {
	to := horizontal(target.Position().Sub(p.Position()))
	dist := to.Len()
	if dist > 2.8 {
		a.walk(tx, p, to, math.Min(0.95, dist-1.5))
		return
	}
	a.face(p, to)
	if now.Sub(a.lastAttack) >= 600*time.Millisecond {
		a.lastAttack = now
		p.AttackEntity(target)
	}
}

// dig breaks the ground block one step ahead. Drops are picked up by walking over them.
func (a *agent) dig(tx *world.Tx, p *player.Player, now time.Time) {
	a.lastDig = now
	pos := p.Position()
	dir := mgl64.Vec3{-math.Sin(a.heading), 0, math.Cos(a.heading)}
	bp := cube.PosFromVec3(pos.Add(dir.Mul(1.2)))
	bp[1] = int(math.Floor(pos.Y())) - 1
	if _, isAir := tx.Block(bp).(block.Air); isAir {
		return
	}
	if bp[1] <= tx.Range().Min()+2 {
		return
	}
	a.face(p, dir)
	p.BreakBlock(bp)
}

func (a *agent) face(p *player.Player, dir mgl64.Vec3) {
	if dir.Len() < 1e-6 {
		return
	}
	yaw := math.Atan2(-dir.X(), dir.Z()) * 180 / math.Pi
	p.Move(mgl64.Vec3{}, yaw-p.Rotation().Yaw(), -p.Rotation().Pitch())
}

// walk moves along the surface towards dir by at most `step` blocks. It refuses to climb or drop more than
// one block in a single step; when blocked it picks a new heading.
func (a *agent) walk(tx *world.Tx, p *player.Player, dir mgl64.Vec3, step float64) {
	if dir.Len() < 1e-6 || step <= 0 {
		return
	}
	dir = dir.Normalize()
	pos := p.Position()
	next := pos.Add(dir.Mul(step))
	ground := float64(tx.HighestBlock(int(math.Floor(next.X())), int(math.Floor(next.Z()))) + 1)
	if math.Abs(ground-pos.Y()) > 1.01 {
		a.heading = a.rng.Float64() * 2 * math.Pi
		return
	}
	delta := mgl64.Vec3{next.X() - pos.X(), ground - pos.Y(), next.Z() - pos.Z()}
	yaw := math.Atan2(-dir.X(), dir.Z()) * 180 / math.Pi
	p.Move(delta, yaw-p.Rotation().Yaw(), -p.Rotation().Pitch())
	a.heading = math.Atan2(-dir.X(), dir.Z())
}
