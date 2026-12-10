package zmfengine

import (
	"encoding/json"
	"math"
	"strconv"
	"strings"
	"time"

	"github.com/df-mc/dragonfly/server/block/cube"
	"github.com/df-mc/dragonfly/server/player"
	"github.com/df-mc/dragonfly/server/world"
)

// SetGoal gives an AI player a strategic goal: "", "gather", "hide", "hunt:<name>" or "follow:<name>".
// The moment-to-moment play (walking, fighting, fleeing, crafting) stays with the player's own utility AI.
func (e *Engine) SetGoal(name, goal string) bool {
	e.mu.Lock()
	a := e.agents[name]
	e.mu.Unlock()
	if a == nil {
		return false
	}
	goal = strings.TrimSpace(goal)
	ok := goal == "" || goal == "gather" || goal == "hide" || strings.HasPrefix(goal, "hunt:") || strings.HasPrefix(goal, "follow:")
	if !ok {
		return false
	}
	a.mu.Lock()
	a.goal = goal
	a.mu.Unlock()
	return true
}

// SetAllies replaces an AI player's allies with a comma-separated list of names. Allies are not attacked,
// unless the player's goal is to hunt one of them (a betrayal).
func (e *Engine) SetAllies(name, csv string) bool {
	e.mu.Lock()
	a := e.agents[name]
	e.mu.Unlock()
	if a == nil {
		return false
	}
	m := map[string]bool{}
	for _, n := range strings.Split(csv, ",") {
		if n = strings.TrimSpace(n); n != "" && n != name {
			m[n] = true
		}
	}
	a.mu.Lock()
	a.allies = m
	a.mu.Unlock()
	return true
}

// Say makes an AI player send a chat message in the world.
func (e *Engine) Say(name, text string) bool {
	e.mu.Lock()
	a := e.agents[name]
	e.mu.Unlock()
	text = strings.TrimSpace(text)
	if a == nil || text == "" {
		return false
	}
	if len(text) > 200 {
		text = text[:200]
	}
	a.do(func(tx *world.Tx, p *player.Player) { p.Chat(text) })
	return true
}

// inWorld runs f inside a world transaction and waits for it (up to two seconds).
func (e *Engine) inWorld(f func(tx *world.Tx)) bool {
	select {
	case <-e.stop:
		return false
	default:
	}
	task := e.w.Do(f)
	select {
	case <-task.Done():
		return true
	case <-time.After(2 * time.Second):
		return false
	}
}

func findPlayer(tx *world.Tx, name string) *player.Player {
	for ent := range tx.Entities() {
		if p, ok := ent.(*player.Player); ok && p.Name() == name {
			return p
		}
	}
	return nil
}

func heldName(p *player.Player) string {
	main, _ := p.HeldItems()
	if main.Empty() {
		return ""
	}
	n, _ := main.Item().EncodeItem()
	return strings.TrimPrefix(n, "minecraft:")
}

type poseOther struct {
	Name string  `json:"name"`
	X    float64 `json:"x"`
	Y    float64 `json:"y"`
	Z    float64 `json:"z"`
	Yaw  float64 `json:"yaw"`
	HP   float64 `json:"hp"`
	Max  float64 `json:"max"`
	Held string  `json:"held"`
}

// Pose returns what a first-person camera for this player needs right now, as JSON: the player's own position,
// look direction, health and held item, and every other player within 64 blocks. Empty string if offline.
func (e *Engine) Pose(name string) string {
	out := ""
	e.inWorld(func(tx *world.Tx) {
		p := findPlayer(tx, name)
		if p == nil {
			return
		}
		pos, rot := p.Position(), p.Rotation()
		others := []poseOther{}
		for ent := range tx.Entities() {
			q, ok := ent.(*player.Player)
			if !ok || q.Name() == name || q.Dead() {
				continue
			}
			qp := q.Position()
			if qp.Sub(pos).Len() > 64 {
				continue
			}
			others = append(others, poseOther{Name: q.Name(), X: qp.X(), Y: qp.Y(), Z: qp.Z(), Yaw: q.Rotation().Yaw(), HP: q.Health(), Max: q.MaxHealth(), Held: heldName(q)})
		}
		data, _ := json.Marshal(map[string]any{
			"name": name, "x": pos.X(), "y": pos.Y(), "z": pos.Z(), "yaw": rot.Yaw(), "pitch": rot.Pitch(),
			"hp": p.Health(), "max": p.MaxHealth(), "held": heldName(p), "dead": p.Dead(),
			"time": tx.World().Time(), "others": others,
		})
		out = string(data)
	})
	return out
}

// Block colour classes sent to the renderer.
func blockClass(name string) int {
	name = strings.TrimPrefix(name, "minecraft:")
	switch {
	case name == "grass_block" || name == "grass":
		return 1
	case name == "dirt":
		return 2
	case name == "stone":
		return 3
	case strings.HasSuffix(name, "_log") || name == "log":
		return 4
	case strings.HasSuffix(name, "leaves") || strings.HasPrefix(name, "leaves"):
		return 5
	case strings.HasSuffix(name, "planks"):
		return 6
	case name == "cobblestone":
		return 7
	case name == "coal_ore":
		return 8
	case name == "iron_ore":
		return 9
	case name == "diamond_ore":
		return 10
	case name == "bedrock":
		return 11
	}
	return 12
}

// Blocks returns the visible blocks around a player as "x,y,z,class;x,y,z,class;…". Only blocks touching air
// are listed, in a box of `radius` blocks horizontally and from 6 below to 14 above the player.
func (e *Engine) Blocks(name string, radius int) string {
	if radius < 4 {
		radius = 4
	}
	if radius > 24 {
		radius = 24
	}
	var sb strings.Builder
	e.inWorld(func(tx *world.Tx) {
		p := findPlayer(tx, name)
		if p == nil {
			return
		}
		c := cube.PosFromVec3(p.Position())
		minY, maxY := c[1]-6, c[1]+14
		size := 2*radius + 1
		h := maxY - minY + 1
		// Read the box once, then test exposure on the grid.
		grid := make([]uint8, size*size*h)
		idx := func(x, y, z int) int { return (x*size+z)*h + y }
		for x := 0; x < size; x++ {
			for z := 0; z < size; z++ {
				for y := 0; y < h; y++ {
					b, ok := tx.BlockLoaded(cube.Pos{c[0] - radius + x, minY + y, c[2] - radius + z})
					if !ok {
						continue
					}
					n, _ := b.EncodeBlock()
					if n == "minecraft:air" {
						continue
					}
					grid[idx(x, y, z)] = uint8(blockClass(n))
				}
			}
		}
		open := func(x, y, z int) bool {
			if x < 0 || z < 0 || x >= size || z >= size || y >= h {
				return true
			}
			if y < 0 {
				return false
			}
			return grid[idx(x, y, z)] == 0
		}
		for x := 0; x < size; x++ {
			for z := 0; z < size; z++ {
				for y := 0; y < h; y++ {
					cl := grid[idx(x, y, z)]
					if cl == 0 {
						continue
					}
					if open(x+1, y, z) || open(x-1, y, z) || open(x, y+1, z) || open(x, y-1, z) || open(x, y, z+1) || open(x, y, z-1) {
						sb.WriteString(strconv.Itoa(c[0] - radius + x))
						sb.WriteByte(',')
						sb.WriteString(strconv.Itoa(minY + y))
						sb.WriteByte(',')
						sb.WriteString(strconv.Itoa(c[2] - radius + z))
						sb.WriteByte(',')
						sb.WriteString(strconv.Itoa(int(cl)))
						sb.WriteByte(';')
					}
				}
			}
		}
	})
	return sb.String()
}

// Observe describes an AI player's situation in a compact JSON form meant for a language model prompt.
func (e *Engine) Observe(name string) string {
	e.mu.Lock()
	a := e.agents[name]
	e.mu.Unlock()
	if a == nil {
		return ""
	}
	goal, allies, _, _, _ := a.snapshotMind()
	allyList := []string{}
	for n := range allies {
		allyList = append(allyList, n)
	}
	out := ""
	e.inWorld(func(tx *world.Tx) {
		p := findPlayer(tx, name)
		if p == nil {
			return
		}
		pos := p.Position()
		type near struct {
			Name     string `json:"name"`
			Distance int    `json:"distance"`
			Hearts   int    `json:"hearts"`
			Health   int    `json:"health"`
			Weapon   string `json:"weapon,omitempty"`
		}
		nearby := []near{}
		for ent := range tx.Entities() {
			q, ok := ent.(*player.Player)
			if !ok || q.Name() == name || q.Dead() {
				continue
			}
			d := q.Position().Sub(pos).Len()
			if d > 48 {
				continue
			}
			nearby = append(nearby, near{Name: q.Name(), Distance: int(math.Round(d)), Hearts: e.hearts.Of(q.Name()), Health: int(q.Health()), Weapon: heldName(q)})
		}
		inv := map[string]int{}
		for _, s := range p.Inventory().Items() {
			n, _ := s.Item().EncodeItem()
			inv[strings.TrimPrefix(n, "minecraft:")] += s.Count()
		}
		data, _ := json.Marshal(map[string]any{
			"name": name, "hearts": e.hearts.Of(name), "health": int(p.Health()), "weapon": heldName(p),
			"inventory": inv, "goal": goal, "allies": allyList, "nearby": nearby,
		})
		out = string(data)
	})
	return out
}
