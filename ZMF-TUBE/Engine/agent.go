package zmfengine

import (
	"hash/fnv"
	"math"
	"math/rand"
	"strings"
	"sync"
	"time"

	"github.com/df-mc/dragonfly/server/block"
	"github.com/df-mc/dragonfly/server/block/cube"
	"github.com/df-mc/dragonfly/server/item"
	"github.com/df-mc/dragonfly/server/player"
	"github.com/df-mc/dragonfly/server/world"
	"github.com/go-gl/mathgl/mgl64"
)

// agent is one headless AI player. It is a real player entity in the world with no network connection:
// everything it does goes through the same server code a human player's actions go through.
//
// This first version uses a small utility AI for moment-to-moment play (flee, fight, dig, wander) and simple
// surface walking. Crafting, building, pathfinding around obstacles and language-model planning come later.
const loaderRadius = 4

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
	goal       string          // "", "hunt:<name>", "follow:<name>", "hide", "gather"
	allies     map[string]bool // players this one will not attack unless hunting them

	// touched only inside world transactions
	heading    float64
	lastAttack time.Time
	lastDig    time.Time
	turnAt     time.Time
	logAt      cube.Pos
	hasLog     bool
	scanAt     time.Time
	armed      bool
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

func isAir(tx *world.Tx, pos cube.Pos) bool {
	_, ok := tx.Block(pos).(block.Air)
	return ok
}

// passable reports whether a player can walk through the block: air, plants and water.
func passable(tx *world.Tx, pos cube.Pos) bool {
	switch tx.Block(pos).(type) {
	case block.Air, block.ShortGrass, block.Flower, block.Water:
		return true
	}
	return false
}

// standY finds where a player can stand in column (x, z) near height `near`: a solid block with two free
// blocks above it. ok is false when the column is blocked or the step is too high.
func standY(tx *world.Tx, x, z, near int) (int, bool) {
	for y := near + 1; y >= near-2; y-- {
		if !passable(tx, cube.Pos{x, y - 1, z}) && passable(tx, cube.Pos{x, y, z}) && passable(tx, cube.Pos{x, y + 1, z}) {
			return y, true
		}
	}
	return 0, false
}

func (a *agent) snapshotMind() (goal string, allies map[string]bool, provoker string, provokedAt time.Time, loader *world.Loader) {
	a.mu.Lock()
	defer a.mu.Unlock()
	return a.goal, a.allies, a.provoker, a.provokedAt, a.loader
}

// think decides and performs one small action. It runs inside the world transaction.
func (a *agent) think(tx *world.Tx, p *player.Player) {
	if p.Dead() {
		return
	}
	now := time.Now()
	pos := p.Position()
	// Knockback or a changed block can leave a player inside a solid block; step out instead of suffocating.
	if fp := cube.PosFromVec3(pos); !passable(tx, fp) || !passable(tx, fp.Add(cube.Pos{0, 1, 0})) {
		p.Teleport(mgl64.Vec3{float64(fp[0]) + 0.5, float64(tx.HighestBlock(fp[0], fp[2]) + 1), float64(fp[2]) + 0.5})
		return
	}
	goal, allies, provName, provAt, loader := a.snapshotMind()
	if loader != nil {
		loader.Move(tx, pos)
		loader.Load(tx, 4)
	}

	// Perceive the other living players.
	var nearest, nearestFoe, provoker, goalTarget *player.Player
	bestAny, bestFoe := math.MaxFloat64, math.MaxFloat64
	goalName := ""
	if i := strings.IndexByte(goal, ':'); i >= 0 {
		goalName = goal[i+1:]
	}
	for ent := range tx.Entities() {
		q, ok := ent.(*player.Player)
		if !ok || q == p || q.Dead() || q.Name() == a.name {
			continue
		}
		d := horizontal(q.Position().Sub(pos)).Len()
		if d < bestAny {
			bestAny, nearest = d, q
		}
		if !allies[q.Name()] && d < bestFoe {
			bestFoe, nearestFoe = d, q
		}
		if q.Name() == provName && now.Sub(provAt) < 20*time.Second {
			provoker = q
		}
		if goalName != "" && q.Name() == goalName {
			goalTarget = q
		}
	}

	a.craft(p)
	lowHealth := p.Health() <= math.Max(4, p.MaxHealth()*0.3)
	switch {
	case lowHealth && nearestFoe != nil && bestFoe < 10:
		a.walk(tx, p, horizontal(pos.Sub(nearestFoe.Position())), 0.9)
	case strings.HasPrefix(goal, "hunt:") && goalTarget != nil:
		a.fight(tx, p, goalTarget, now)
	case provoker != nil:
		a.fight(tx, p, provoker, now)
	case strings.HasPrefix(goal, "follow:") && goalTarget != nil:
		to := horizontal(goalTarget.Position().Sub(pos))
		if to.Len() > 4 {
			a.walk(tx, p, to, 0.8)
		} else {
			a.face(p, to)
		}
	case goal == "hide" && nearest != nil && bestAny < 20:
		a.walk(tx, p, horizontal(pos.Sub(nearest.Position())), 0.8)
	case goal != "gather" && goal != "hide" && nearestFoe != nil && bestFoe < 18 && (a.aggression >= 0.8 || (a.aggression >= 0.5 && a.armed)):
		a.fight(tx, p, nearestFoe, now)
	case !a.armed && a.gatherWood(tx, p, now):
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

func isLog(b world.Block) bool { _, ok := b.(block.Log); return ok }

// gatherWood walks to the nearest tree and chops it by hand (about one log every three seconds, like a real
// player without an axe). It returns false when there is no tree nearby.
func (a *agent) gatherWood(tx *world.Tx, p *player.Player, now time.Time) bool {
	pos := p.Position()
	feet := cube.PosFromVec3(pos)
	if a.hasLog && !isLog(tx.Block(a.logAt)) {
		a.hasLog = false
	}
	if !a.hasLog && now.After(a.scanAt) {
		a.scanAt = now.Add(3 * time.Second)
		best := math.MaxFloat64
		for dx := -12; dx <= 12; dx++ {
			for dz := -12; dz <= 12; dz++ {
				for dy := -2; dy <= 3; dy++ {
					bp := cube.Pos{feet[0] + dx, feet[1] + dy, feet[2] + dz}
					if isLog(tx.Block(bp)) {
						d := float64(dx*dx+dz*dz) + float64(dy*dy)*0.1
						if d < best {
							best, a.logAt, a.hasLog = d, bp, true
						}
					}
				}
			}
		}
	}
	if !a.hasLog {
		return false
	}
	to := mgl64.Vec3{float64(a.logAt[0]) + 0.5 - pos.X(), 0, float64(a.logAt[2]) + 0.5 - pos.Z()}
	if to.Len() > 2.2 {
		before := p.Position()
		a.walk(tx, p, to, math.Min(0.6, to.Len()-1.2))
		if p.Position().ApproxEqual(before) {
			a.hasLog = false // blocked: look for another tree after wandering a little
			a.scanAt = now.Add(4 * time.Second)
			return false
		}
		return true
	}
	a.face(p, to)
	if now.Sub(a.lastDig) >= 3*time.Second {
		a.lastDig = now
		// Take the lowest log of this trunk that is within reach.
		target := a.logAt
		for y := feet[1] - 1; y <= feet[1]+4; y++ {
			if bp := (cube.Pos{a.logAt[0], y, a.logAt[2]}); isLog(tx.Block(bp)) {
				target = bp
				break
			}
		}
		p.BreakBlock(target)
	}
	return true
}

func countItem(p *player.Player, match func(world.Item) bool) int {
	n := 0
	for _, s := range p.Inventory().Items() {
		if match(s.Item()) {
			n += s.Count()
		}
	}
	return n
}

func take(p *player.Player, n int, match func(world.Item) bool) bool {
	return p.Inventory().RemoveItemFunc(n, func(s item.Stack) bool { return match(s.Item()) }) == nil
}

func itemLog(i world.Item) bool    { _, ok := i.(block.Log); return ok }
func itemPlanks(i world.Item) bool { _, ok := i.(block.Planks); return ok }
func itemStick(i world.Item) bool  { _, ok := i.(item.Stick); return ok }
func itemSword(i world.Item) bool  { _, ok := i.(item.Sword); return ok }

// craft applies the vanilla hand-crafting recipes the player has ingredients for: log → 4 planks,
// 2 planks → 4 sticks, 2 planks + 1 stick → wooden sword. Ingredients are consumed like in the game.
func (a *agent) craft(p *player.Player) {
	inv := p.Inventory()
	if countItem(p, itemSword) > 0 {
		if main, off := p.HeldItems(); !itemSword(main.Item()) {
			if slot, ok := inv.FirstFunc(func(s item.Stack) bool { return itemSword(s.Item()) }); ok {
				sword, _ := inv.Item(slot)
				_ = inv.SetItem(slot, main)
				p.SetHeldItems(sword, off)
			}
		}
		a.armed = true
		return
	}
	a.armed = false
	if countItem(p, itemLog) > 0 && countItem(p, itemPlanks) < 4 && take(p, 1, itemLog) {
		_, _ = inv.AddItem(item.NewStack(block.Planks{Wood: block.OakWood()}, 4))
		a.note(p, "craft", "minecraft:planks")
	}
	if countItem(p, itemStick) == 0 && countItem(p, itemPlanks) >= 4 && take(p, 2, itemPlanks) {
		_, _ = inv.AddItem(item.NewStack(item.Stick{}, 4))
		a.note(p, "craft", "minecraft:stick")
	}
	if countItem(p, itemStick) >= 1 && countItem(p, itemPlanks) >= 2 && take(p, 2, itemPlanks) && take(p, 1, itemStick) {
		_, _ = inv.AddItem(item.NewStack(item.Sword{Tier: item.ToolTierWood}, 1))
		a.note(p, "craft", "minecraft:wooden_sword")
		a.e.emit(Event{Kind: "craft", Player: a.name, Text: "wooden sword"})
	}
}

func (a *agent) note(p *player.Player, kind, target string) {
	pos, rot := p.Position(), p.Rotation()
	a.e.rec.Add(a.name, Frame{Kind: kind, X: pos.X(), Y: pos.Y(), Z: pos.Z(), Yaw: rot.Yaw(), Pitch: rot.Pitch(), Health: p.Health(), Target: target})
}

func (a *agent) face(p *player.Player, dir mgl64.Vec3) {
	if dir.Len() < 1e-6 {
		return
	}
	yaw := math.Atan2(-dir.X(), dir.Z()) * 180 / math.Pi
	p.Move(mgl64.Vec3{}, yaw-p.Rotation().Yaw(), -p.Rotation().Pitch())
}

// walk moves along the ground towards dir by at most `step` blocks. It will step up or down one block and
// walk under trees; when the way is blocked it picks a new heading.
func (a *agent) walk(tx *world.Tx, p *player.Player, dir mgl64.Vec3, step float64) {
	if dir.Len() < 1e-6 || step <= 0 {
		return
	}
	dir = dir.Normalize()
	pos := p.Position()
	next := pos.Add(dir.Mul(step))
	y, ok := standY(tx, int(math.Floor(next.X())), int(math.Floor(next.Z())), int(math.Floor(pos.Y()+0.01)))
	if !ok {
		a.heading = a.rng.Float64() * 2 * math.Pi
		a.turnAt = time.Now().Add(2 * time.Second)
		return
	}
	delta := mgl64.Vec3{next.X() - pos.X(), float64(y) - pos.Y(), next.Z() - pos.Z()}
	yaw := math.Atan2(-dir.X(), dir.Z()) * 180 / math.Pi
	p.Move(delta, yaw-p.Rotation().Yaw(), -p.Rotation().Pitch())
	a.heading = math.Atan2(-dir.X(), dir.Z())
}
