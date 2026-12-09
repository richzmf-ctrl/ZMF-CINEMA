// WorldFamilyTree RTV - house definition (ZMF Scene Description), procedural builder
// and navigation. The house is data: a JSON scene description that JARVIS' House
// Theme Designer can rewrite, validated before it is used for a season.
#pragma once
#include <string>
#include <vector>
#include <map>
#include <memory>
#include "core/Math.h"
#include "core/Json.h"
#include "render/Mesh.h"

namespace zmf {

struct Room {
    std::string id, name, type;     // type: living, kitchen, bedroom, diary, hoh, yard, pool, arena, ...
    int level = 0;
    float x0 = 0, z0 = 0, x1 = 0, z1 = 0;
    bool outdoor = false;
    bool hidden = false;            // secret rooms (not on public maps)
    bool production = false;        // not accessible to houseguests
    int beds = 0;
    std::string style;              // theme style key override
    AABB box(float floorY, float h) const { return AABB({x0, floorY, z0}, {x1, floorY + h, z1}); }
    bool contains(float x, float z) const { return x >= x0 && x <= x1 && z >= z0 && z <= z1; }
    Vec3 center(float y) const { return {(x0 + x1) * 0.5f, y, (z0 + z1) * 0.5f}; }
};

struct Door {
    std::string a, b;               // room ids (b may be "outside")
    float x = 0, z = 0, width = 1.1f;
    int level = 0;
    bool hidden = false, locked = false;
    bool vertical = false;          // computed: true if the wall runs along Z (door on an X edge)
};

struct Stairs {
    std::string from, to;           // room ids on lower and upper floor
    Vec2 start, end;                // bottom and top (XZ)
    float width = 1.2f;
};

struct Seat {                        // interaction point on furniture
    Vec3 pos; float yaw = 0;
    std::string pose;               // sit, lie, stand, swim, use
};

struct Furniture {
    std::string id, type, room, tag;
    Vec3 pos; float yaw = 0;        // degrees in definition, radians at runtime
    Vec3 size;                      // footprint box (computed from type)
    std::vector<Seat> seats;        // world-space interaction points
    bool blocksNav = true;
};

struct CameraDef {
    int number = 0;
    std::string name, room;
    Vec3 pos, target;
    float fov = 62.f;
    bool ptz = true;
};

struct LevelDef { int level = 0; float y = 0; float height = 3.f; };

struct HouseDef {
    std::string name = "House";
    std::string theme = "modern_generations";
    std::vector<LevelDef> levels;
    std::vector<Room> rooms;
    std::vector<Door> doors;
    std::vector<Stairs> stairs;
    std::vector<Furniture> furniture;
    std::vector<CameraDef> cameras;
    AABB site;
    Json source;                    // original description for archiving

    static bool fromJson(const Json& j, HouseDef& out, std::string& err);
    Json toJson() const;
    const Room* room(const std::string& id) const;
    const Room* roomAt(const Vec3& p) const;
    const Room* roomOfType(const std::string& type) const;
    std::vector<const Room*> roomsOfType(const std::string& type) const;
    float levelY(int level) const;
    int levelAtY(float y) const;
};

// Theme = palette + materials per room type; produced by the House Theme Designer.
struct Theme {
    std::string id = "modern_generations", name = "Modern Generations";
    std::string description;
    std::map<std::string, Material> floors, walls;   // by room type ("*" default)
    Material ceiling, exterior, roof, trim, accent, fabricA, fabricB, wood, metal, lawn, water, stone;
    std::map<std::string, std::string> roomNames;    // room id -> themed display name
    Color lightColor{1.0f, 0.93f, 0.82f};
    std::string furnitureStyle = "modern";           // modern, royal, rustic, futuristic, tropical
    static Theme defaultTheme();
    static Theme fromJson(const Json& j);
    Json toJson() const;
    const Material& floorFor(const std::string& type) const;
    const Material& wallFor(const std::string& type) const;
};

// --------------------------------------------------------------- Navigation
class NavGrid {
public:
    static constexpr float CELL = 0.25f;
    void build(const HouseDef& h, float agentRadius = 0.28f);
    bool walkable(int level, int cx, int cz) const;
    bool walkableAt(int level, float x, float z) const;
    // Returns world waypoints (with y). Empty if unreachable.
    std::vector<Vec3> findPath(const Vec3& from, const Vec3& to, int maxExpand = 60000) const;
    Vec3 nearestWalkable(const Vec3& p) const;
    bool lineOfSight(int level, float x0, float z0, float x1, float z1) const;
    int width() const { return w_; }
    int depth() const { return d_; }
    int levels() const { return (int)cells_.size(); }
    int walkableCount(int level) const;
    // Stair geometry lookup: returns y on a stair if (x,z) is on stair footprint.
    bool stairHeight(float x, float z, float& y) const;
private:
    struct StairLink { int lowCell, highCell; Vec3 low, high; Vec2 a, b; float width; };
    int idx(int cx, int cz) const { return cz * w_ + cx; }
    void markRect(int level, float x0, float z0, float x1, float z1, uint8_t v);
    float ox_ = 0, oz_ = 0;
    int w_ = 0, d_ = 0;
    std::vector<std::vector<uint8_t>> cells_;   // per level: 1 walkable
    std::vector<float> levelY_;
    std::vector<StairLink> stairs_;
    std::vector<int> comp_;                      // connected component per cell (all levels), -1 blocked
    void labelComponents();
    // A* scratch (NavGrid is used from the simulation thread only)
    mutable std::vector<float> g_;
    mutable std::vector<int> parent_;
    mutable std::vector<uint32_t> stamp_;
    mutable uint32_t gen_ = 0;
public:
    int componentAt(const Vec3& p) const;
};

// --------------------------------------------------------------- Built geometry
struct HouseGeometry {
    struct Batch { Material mat; Mesh mesh; int level = 0; bool shadowOnly = false; };
    std::vector<Batch> batches;
    std::vector<PointLight> lights;
    std::vector<AABB> roofs;
    struct DoorVisual { int doorIndex; Vec3 hinge; float closedYaw; float width; int level; Mesh panel; Material mat; };
    std::vector<DoorVisual> doors;
    size_t triangleCount() const { size_t n = 0; for (auto& b : batches) n += b.mesh.triCount(); return n; }
};

class HouseBuilder {
public:
    static void build(const HouseDef& def, const Theme& theme, HouseGeometry& out);
    static void furnitureMetrics(Furniture& f);          // size + seats from type
    static Mesh furnitureMesh(const Furniture& f, const Theme& theme, std::vector<std::pair<Material, Mesh>>& parts);
};

// Validation used before approving a renovated design.
struct HouseValidation {
    bool ok = true;
    std::vector<std::string> errors, warnings;
    Json toJson() const;
};
HouseValidation validateHouse(const HouseDef& def, const NavGrid& nav);

} // namespace zmf
