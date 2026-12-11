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

// hotbar lists the nine hotbar slots as "name*count" (empty string for an empty slot).
func hotbar(p *player.Player) []string {
	out := make([]string, 9)
	for i := range out {
		st, err := p.Inventory().Item(i)
		if err != nil || st.Empty() {
			continue
		}
		n, _ := st.Item().EncodeItem()
		out[i] = strings.TrimPrefix(n, "minecraft:") + "*" + strconv.Itoa(st.Count())
	}
	return out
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
			"food": p.Food(), "hotbar": hotbar(p),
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
	case name == "sand":
		return 13
	case name == "water" || name == "flowing_water":
		return 14
	case name == "short_grass" || name == "tallgrass" || name == "fern":
		return 15
	case name == "dandelion" || name == "yellow_flower":
		return 16
	case name == "gravel":
		return 17
	case name == "crafting_table":
		return 18
	}
	return 12
}

// seeThrough classes sit on top of the ground (trees, plants, water) and never count as the ground itself.
func seeThrough(class uint8) bool {
	return class == 4 || class == 5 || class == 14 || class == 15 || class == 16
}

// Blocks returns the visible blocks around a player as "x,y,z,class;x,y,z,class;…". It walks each column from
// its highest block down to the ground, then lists the ground and any cliff face down to the lowest
// neighbouring column. Caves and overhangs below the surface are not listed.
func (e *Engine) Blocks(name string, radius int) string {
	if radius < 4 {
		radius = 4
	}
	if radius > 48 {
		radius = 48
	}
	var sb strings.Builder
	e.inWorld(func(tx *world.Tx) {
		p := findPlayer(tx, name)
		if p == nil {
			return
		}
		c := cube.PosFromVec3(p.Position())
		size := 2*radius + 1
		minY := tx.Range().Min()
		ground := make([]int, size*size)
		groundClass := make([]uint8, size*size)
		emit := func(x, y, z int, cl uint8) {
			sb.WriteString(strconv.Itoa(x))
			sb.WriteByte(',')
			sb.WriteString(strconv.Itoa(y))
			sb.WriteByte(',')
			sb.WriteString(strconv.Itoa(z))
			sb.WriteByte(',')
			sb.WriteString(strconv.Itoa(int(cl)))
			sb.WriteByte(';')
		}
		classAt := func(pos cube.Pos) uint8 {
			n, _ := tx.Block(pos).EncodeBlock()
			if n == "minecraft:air" {
				return 0
			}
			return uint8(blockClass(n))
		}
		for x := 0; x < size; x++ {
			for z := 0; z < size; z++ {
				wx, wz := c[0]-radius+x, c[2]-radius+z
				y := tx.HighestBlock(wx, wz)
				g, gc := minY, uint8(11)
				for ; y > minY && y > c[1]-48; y-- {
					cl := classAt(cube.Pos{wx, y, wz})
					if cl == 0 {
						continue
					}
					if seeThrough(cl) {
						emit(wx, y, wz, cl)
						continue
					}
					g, gc = y, cl
					break
				}
				ground[x*size+z], groundClass[x*size+z] = g, gc
			}
		}
		at := func(x, z, self int) int {
			if x < 0 || z < 0 || x >= size || z >= size {
				return self
			}
			return ground[x*size+z]
		}
		for x := 0; x < size; x++ {
			for z := 0; z < size; z++ {
				wx, wz := c[0]-radius+x, c[2]-radius+z
				g := ground[x*size+z]
				low := min(at(x+1, z, g), at(x-1, z, g), at(x, z+1, g), at(x, z-1, g)) + 1
				if low < g-20 {
					low = g - 20
				}
				emit(wx, g, wz, groundClass[x*size+z])
				for y := g - 1; y >= low; y-- {
					if cl := classAt(cube.Pos{wx, y, wz}); cl != 0 {
						emit(wx, y, wz, cl)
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
