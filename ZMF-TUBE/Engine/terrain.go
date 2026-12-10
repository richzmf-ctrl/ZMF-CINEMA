package zmfengine

import (
	"math"

	"github.com/df-mc/dragonfly/server/block"
	"github.com/df-mc/dragonfly/server/block/cube"
	"github.com/df-mc/dragonfly/server/world"
	"github.com/df-mc/dragonfly/server/world/biome"
	"github.com/df-mc/dragonfly/server/world/chunk"
)

// Terrain is a small natural-looking overworld generator: rolling hills, dirt and stone layers, ores and
// oak trees. It is not Minecraft's own terrain algorithm (Dragonfly does not include one); it exists so the
// AI players have wood, stone and ore to actually gather.
type Terrain struct {
	seed                                     int64
	grass, dirt, stone, bedrock, log, leaves uint32
	coal, iron, diamond                      uint32
	plains                                   uint32
}

const baseHeight = 66

func NewTerrain(seed int64) *Terrain {
	rid := world.BlockRuntimeID
	return &Terrain{
		seed:    seed,
		grass:   rid(block.Grass{}),
		dirt:    rid(block.Dirt{}),
		stone:   rid(block.Stone{}),
		bedrock: rid(block.Bedrock{}),
		log:     rid(block.Log{Wood: block.OakWood(), Axis: cube.Y}),
		leaves:  rid(block.Leaves{Type: block.OakLeaves(), Persistent: true}),
		coal:    rid(block.CoalOre{Type: block.StoneOre()}),
		iron:    rid(block.IronOre{Type: block.StoneOre()}),
		diamond: rid(block.DiamondOre{Type: block.StoneOre()}),
		plains:  uint32(biome.Plains{}.EncodeBiome()),
	}
}

func (t *Terrain) hash(x, y, z int64) uint64 {
	h := uint64(t.seed)*0x9E3779B97F4A7C15 ^ uint64(x)*0xBF58476D1CE4E5B9 ^ uint64(y)*0x94D049BB133111EB ^ uint64(z)*0xD6E8FEB86659FD93
	h ^= h >> 31
	h *= 0x7FB5D329728EA185
	h ^= h >> 27
	h *= 0x81DADEF4BC2DD44D
	h ^= h >> 33
	return h
}

func (t *Terrain) lattice(x, z int64) float64 { return float64(t.hash(x, 0, z)%10000) / 10000 }

func smooth(v float64) float64 { return v * v * (3 - 2*v) }

// noise is bilinear value noise in 0...1.
func (t *Terrain) noise(x, z, scale float64) float64 {
	fx, fz := x/scale, z/scale
	x0, z0 := math.Floor(fx), math.Floor(fz)
	tx, tz := smooth(fx-x0), smooth(fz-z0)
	ix, iz := int64(x0), int64(z0)
	a, b := t.lattice(ix, iz), t.lattice(ix+1, iz)
	c, d := t.lattice(ix, iz+1), t.lattice(ix+1, iz+1)
	return (a*(1-tx)+b*tx)*(1-tz) + (c*(1-tx)+d*tx)*tz
}

// Height is the y of the grass block at a column. Steps are gentle so players can walk the land.
func (t *Terrain) Height(x, z int) int {
	fx, fz := float64(x), float64(z)
	h := t.noise(fx, fz, 48)*10 + t.noise(fx, fz, 17)*3
	// Keep the area around spawn flat-ish so players do not start on a cliff.
	d := math.Hypot(fx, fz)
	if d < 24 {
		k := d / 24
		h = h*k + 6*(1-k)
	}
	return baseHeight + int(h)
}

func (t *Terrain) GenerateChunk(pos world.ChunkPos, c *chunk.Chunk) {
	minY := int16(c.Range().Min())
	maxY := int16(c.Range().Max())
	bx, bz := int(pos[0])*16, int(pos[1])*16
	var heights [16][16]int
	for x := 0; x < 16; x++ {
		for z := 0; z < 16; z++ {
			wx, wz := bx+x, bz+z
			top := t.Height(wx, wz)
			heights[x][z] = top
			c.SetBlock(uint8(x), minY, uint8(z), 0, t.bedrock)
			for y := int(minY) + 1; y <= top; y++ {
				id := t.stone
				switch {
				case y == top:
					id = t.grass
				case y >= top-3:
					id = t.dirt
				default:
					r := t.hash(int64(wx), int64(y), int64(wz)) % 1000
					switch {
					case r < 14:
						id = t.coal
					case r < 22 && y < 56:
						id = t.iron
					case r < 24 && y < 8:
						id = t.diamond
					}
				}
				c.SetBlock(uint8(x), int16(y), uint8(z), 0, id)
			}
			for y := minY; y <= maxY; y += 4 {
				c.SetBiome(uint8(x), y, uint8(z), t.plains)
			}
		}
	}
	// Trees: kept fully inside the chunk so generation never depends on neighbours.
	for x := 2; x <= 13; x++ {
		for z := 2; z <= 13; z++ {
			wx, wz := bx+x, bz+z
			if t.hash(int64(wx), 7777, int64(wz))%100 >= 2 || math.Hypot(float64(wx), float64(wz)) < 8 {
				continue
			}
			top := heights[x][z]
			trunk := 4 + int(t.hash(int64(wx), 8888, int64(wz))%2)
			for dy := trunk - 1; dy <= trunk+1; dy++ {
				r := 2
				if dy == trunk+1 {
					r = 1
				}
				for dx := -r; dx <= r; dx++ {
					for dz := -r; dz <= r; dz++ {
						if r == 2 && (dx == -2 || dx == 2) && (dz == -2 || dz == 2) {
							continue
						}
						c.SetBlock(uint8(x+dx), int16(top+dy), uint8(z+dz), 0, t.leaves)
					}
				}
			}
			for dy := 1; dy <= trunk; dy++ {
				c.SetBlock(uint8(x), int16(top+dy), uint8(z), 0, t.log)
			}
		}
	}
}

func (t *Terrain) DefaultSpawn(dim world.Dimension) cube.Pos {
	return cube.Pos{0, t.Height(0, 0) + 1, 0}
}
