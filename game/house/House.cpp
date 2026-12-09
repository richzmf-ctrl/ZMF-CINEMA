#include "House.h"
#include "core/Log.h"
#include <queue>
#include <set>
#include <unordered_map>
#include <cstring>

namespace zmf {

static Color parseColor(const Json& j, const Color& def) {
    if (j.isString()) {
        std::string s = j.str();
        if (!s.empty() && s[0] == '#') s = s.substr(1);
        if (s.size() == 6) return Color::hex((uint32_t)strtoul(s.c_str(), nullptr, 16));
    }
    if (j.isArray() && j.size() >= 3) return Color(j[0].f(), j[1].f(), j[2].f());
    return def;
}
static std::string colorHex(const Color& c) {
    char b[16]; snprintf(b, sizeof b, "#%02x%02x%02x", int(saturate(c.r) * 255), int(saturate(c.g) * 255), int(saturate(c.b) * 255));
    return b;
}
static Pattern parsePattern(const std::string& s) {
    static const std::map<std::string, Pattern> m = {
        {"solid", Pattern::Solid}, {"checker", Pattern::Checker}, {"wood", Pattern::WoodPlanks}, {"tiles", Pattern::Tiles},
        {"carpet", Pattern::Carpet}, {"grass", Pattern::Grass}, {"water", Pattern::Water}, {"stripes", Pattern::Stripes},
        {"stone", Pattern::Stone}, {"marble", Pattern::Marble}, {"fabric", Pattern::Fabric}, {"screen", Pattern::Screen}, {"metal", Pattern::Metal}};
    auto it = m.find(s);
    return it == m.end() ? Pattern::Solid : it->second;
}
static const char* patternName(Pattern p) {
    switch (p) {
        case Pattern::Checker: return "checker"; case Pattern::WoodPlanks: return "wood"; case Pattern::Tiles: return "tiles";
        case Pattern::Carpet: return "carpet"; case Pattern::Grass: return "grass"; case Pattern::Water: return "water";
        case Pattern::Stripes: return "stripes"; case Pattern::Stone: return "stone"; case Pattern::Marble: return "marble";
        case Pattern::Fabric: return "fabric"; case Pattern::Screen: return "screen"; case Pattern::Metal: return "metal";
        default: return "solid";
    }
}
static Material parseMaterial(const Json& j, const Material& def) {
    if (j.isNull()) return def;
    Material m = def;
    if (j.isString()) { m.base = parseColor(j, def.base); m.pattern = Pattern::Solid; return m; }
    m.base = parseColor(j.get("a"), def.base);
    m.secondary = parseColor(j.get("b"), def.secondary);
    if (j.has("pattern")) m.pattern = parsePattern(j.get("pattern").str());
    m.patternScale = j.get("scale").f(def.patternScale);
    m.specular = j.get("specular").f(def.specular);
    m.emissive = j.get("emissive").f(def.emissive);
    return m;
}
static Json materialJson(const Material& m) {
    Json j = Json::object();
    j["a"] = colorHex(m.base); j["b"] = colorHex(m.secondary); j["pattern"] = patternName(m.pattern);
    j["scale"] = m.patternScale; j["specular"] = m.specular; j["emissive"] = m.emissive;
    return j;
}

// ------------------------------------------------------------------ HouseDef
bool HouseDef::fromJson(const Json& j, HouseDef& h, std::string& err) {
    if (j.get("format").str() != "zmf-scene-description") { err = "not a ZMF scene description"; return false; }
    h = HouseDef();
    h.source = j;
    h.name = j.get("name").str("House");
    h.theme = j.get("theme").str("modern_generations");
    for (auto& l : j.get("levels").items()) h.levels.push_back({l.get("level").i(), l.get("y").f(), l.get("height").f(3.f)});
    if (h.levels.empty()) h.levels.push_back({0, 0, 3});
    for (auto& r : j.get("rooms").items()) {
        Room rm;
        rm.id = r.get("id").str(); rm.name = r.get("name").str(rm.id); rm.type = r.get("type").str("room");
        rm.level = r.get("level").i();
        const Json& rc = r.get("rect");
        if (rc.size() != 4) { err = "room " + rm.id + " has invalid rect"; return false; }
        rm.x0 = std::min(rc[0].f(), rc[2].f()); rm.z0 = std::min(rc[1].f(), rc[3].f());
        rm.x1 = std::max(rc[0].f(), rc[2].f()); rm.z1 = std::max(rc[1].f(), rc[3].f());
        rm.outdoor = r.get("outdoor").boolean(); rm.hidden = r.get("hidden").boolean();
        rm.production = r.get("production").boolean(); rm.beds = r.get("beds").i();
        rm.style = r.get("style").str();
        if (rm.id.empty()) { err = "room without id"; return false; }
        h.rooms.push_back(rm);
    }
    for (auto& d : j.get("doors").items()) {
        Door dr;
        dr.a = d.get("a").str(); dr.b = d.get("b").str();
        dr.x = d.get("pos")[0].f(); dr.z = d.get("pos")[1].f();
        dr.width = d.get("width").f(1.1f);
        dr.hidden = d.get("hidden").boolean(); dr.locked = d.get("locked").boolean();
        const Room* ra = h.room(dr.a);
        dr.level = d.has("level") ? d.get("level").i() : (ra ? ra->level : 0);
        if (dr.width <= 0.01f) continue;
        // Determine wall orientation: door lies on an X edge (vertical wall) or Z edge.
        if (ra) {
            float dx = std::min(std::fabs(dr.x - ra->x0), std::fabs(dr.x - ra->x1));
            float dz = std::min(std::fabs(dr.z - ra->z0), std::fabs(dr.z - ra->z1));
            dr.vertical = dx < dz;
        }
        h.doors.push_back(dr);
    }
    for (auto& s : j.get("stairs").items()) {
        Stairs st; st.from = s.get("from").str(); st.to = s.get("to").str();
        st.start = {s.get("start")[0].f(), s.get("start")[1].f()};
        st.end = {s.get("end")[0].f(), s.get("end")[1].f()};
        st.width = s.get("width").f(1.2f);
        h.stairs.push_back(st);
    }
    int fi = 0;
    for (auto& f : j.get("furniture").items()) {
        Furniture fu;
        fu.type = f.get("type").str(); fu.room = f.get("room").str(); fu.tag = f.get("tag").str();
        fu.id = f.get("id").str(fu.type + "_" + std::to_string(fi++));
        const Room* rm = h.room(fu.room);
        float y = rm ? h.levelY(rm->level) : 0.f;
        fu.pos = {f.get("pos")[0].f(), y, f.get("pos")[1].f()};
        fu.yaw = deg2rad(f.get("yaw").f());
        fu.size = {f.get("w").f(0), 0, 0};
        HouseBuilder::furnitureMetrics(fu);
        h.furniture.push_back(fu);
    }
    for (auto& c : j.get("cameras").items()) {
        CameraDef cd;
        cd.number = c.get("number").i(); cd.name = c.get("name").str(); cd.room = c.get("room").str();
        cd.pos = {c.get("pos")[0].f(), c.get("pos")[1].f(), c.get("pos")[2].f()};
        cd.target = {c.get("target")[0].f(), c.get("target")[1].f(), c.get("target")[2].f()};
        cd.fov = c.get("fov").f(62.f);
        cd.ptz = !c.has("ptz") || c.get("ptz").boolean();
        h.cameras.push_back(cd);
    }
    for (auto& r : h.rooms) { h.site.expand({r.x0, 0, r.z0}); h.site.expand({r.x1, 6, r.z1}); }
    h.site.mn = h.site.mn - Vec3(4, 0, 4); h.site.mx = h.site.mx + Vec3(4, 0, 4);
    return true;
}

Json HouseDef::toJson() const {
    Json j = Json::object();
    j["format"] = "zmf-scene-description"; j["version"] = 1; j["name"] = name; j["theme"] = theme;
    Json lv = Json::array();
    for (auto& l : levels) { Json o; o["level"] = l.level; o["y"] = l.y; o["height"] = l.height; lv.push(o); }
    j["levels"] = lv;
    Json rs = Json::array();
    for (auto& r : rooms) {
        Json o; o["id"] = r.id; o["name"] = r.name; o["type"] = r.type; o["level"] = r.level;
        Json rc = Json::array(); rc.push(r.x0); rc.push(r.z0); rc.push(r.x1); rc.push(r.z1); o["rect"] = rc;
        if (r.outdoor) o["outdoor"] = true;
        if (r.hidden) o["hidden"] = true;
        if (r.production) o["production"] = true;
        if (r.beds) o["beds"] = r.beds;
        if (!r.style.empty()) o["style"] = r.style;
        rs.push(o);
    }
    j["rooms"] = rs;
    Json ds = Json::array();
    for (auto& d : doors) {
        Json o; o["a"] = d.a; o["b"] = d.b; Json p = Json::array(); p.push(d.x); p.push(d.z); o["pos"] = p;
        o["width"] = d.width; o["level"] = d.level;
        if (d.hidden) o["hidden"] = true;
        if (d.locked) o["locked"] = true;
        ds.push(o);
    }
    j["doors"] = ds;
    Json ss = Json::array();
    for (auto& s : stairs) {
        Json o; o["from"] = s.from; o["to"] = s.to;
        Json a = Json::array(); a.push(s.start.x); a.push(s.start.y); o["start"] = a;
        Json b = Json::array(); b.push(s.end.x); b.push(s.end.y); o["end"] = b;
        o["width"] = s.width; ss.push(o);
    }
    j["stairs"] = ss;
    Json fs = Json::array();
    for (auto& f : furniture) {
        Json o; o["id"] = f.id; o["type"] = f.type; o["room"] = f.room;
        if (!f.tag.empty()) o["tag"] = f.tag;
        Json p = Json::array(); p.push(f.pos.x); p.push(f.pos.z); o["pos"] = p;
        o["yaw"] = f.yaw * 180.f / PI;
        if (f.type == "kitchen_counter") o["w"] = f.size.x;
        fs.push(o);
    }
    j["furniture"] = fs;
    Json cs = Json::array();
    for (auto& c : cameras) {
        Json o; o["number"] = c.number; o["name"] = c.name; o["room"] = c.room;
        Json p = Json::array(); p.push(c.pos.x); p.push(c.pos.y); p.push(c.pos.z); o["pos"] = p;
        Json t = Json::array(); t.push(c.target.x); t.push(c.target.y); t.push(c.target.z); o["target"] = t;
        o["fov"] = c.fov; if (!c.ptz) o["ptz"] = false;
        cs.push(o);
    }
    j["cameras"] = cs;
    return j;
}

const Room* HouseDef::room(const std::string& id) const {
    for (auto& r : rooms) if (r.id == id) return &r;
    return nullptr;
}
const Room* HouseDef::roomAt(const Vec3& p) const {
    int lvl = levelAtY(p.y);
    const Room* best = nullptr; float bestArea = 1e30f;
    for (auto& r : rooms) {
        if (r.level != lvl || !r.contains(p.x, p.z)) continue;
        float a = (r.x1 - r.x0) * (r.z1 - r.z0);
        if (a < bestArea) { bestArea = a; best = &r; }
    }
    return best;
}
const Room* HouseDef::roomOfType(const std::string& type) const {
    for (auto& r : rooms) if (r.type == type) return &r;
    return nullptr;
}
std::vector<const Room*> HouseDef::roomsOfType(const std::string& type) const {
    std::vector<const Room*> v;
    for (auto& r : rooms) if (r.type == type) v.push_back(&r);
    return v;
}
float HouseDef::levelY(int level) const {
    for (auto& l : levels) if (l.level == level) return l.y;
    return 0.f;
}
int HouseDef::levelAtY(float y) const {
    int best = 0;
    for (auto& l : levels) if (y >= l.y - 0.6f) best = std::max(best, l.level);
    return best;
}

// ------------------------------------------------------------------ Theme
Theme Theme::defaultTheme() {
    Theme t;
    t.description = "Modern luxury house celebrating generations of family history: warm woods, family-portrait galleries and heritage tones.";
    t.floors["*"] = Material::pat(Pattern::WoodPlanks, Color::hex(0xa77b52), Color::hex(0x7a5232), 1.0f);
    t.floors["kitchen"] = Material::pat(Pattern::Tiles, Color::hex(0xe9e4da), Color::hex(0xb7b0a3), 0.6f);
    t.floors["dining"] = Material::pat(Pattern::Tiles, Color::hex(0xd8d0c2), Color::hex(0xa69c8c), 0.8f);
    t.floors["bathroom"] = Material::pat(Pattern::Tiles, Color::hex(0xdfe8ec), Color::hex(0x9aa8ae), 0.4f);
    t.floors["pantry"] = t.floors["kitchen"]; t.floors["storage"] = Material::solid(Color::hex(0x8c8c8c));
    t.floors["bedroom"] = Material::pat(Pattern::Carpet, Color::hex(0x6d5a7a), Color::hex(0x4e3f59), 1);
    t.floors["havenot"] = Material::pat(Pattern::Checker, Color::hex(0x8b8f2a), Color::hex(0x5c5f19), 0.5f);
    t.floors["diary"] = Material::pat(Pattern::Carpet, Color::hex(0x2a2440), Color::hex(0x1b1730), 1);
    t.floors["hoh"] = Material::pat(Pattern::Carpet, Color::hex(0x9c2f3b), Color::hex(0x6f1f29), 1);
    t.floors["secret"] = Material::pat(Pattern::Tiles, Color::hex(0x303844), Color::hex(0x1a1f26), 0.5f);
    t.floors["control"] = Material::solid(Color::hex(0x2a2d33));
    t.floors["yard"] = Material::pat(Pattern::Grass, Color::hex(0x4f8f3a), Color::hex(0x2f6b25), 1);
    t.floors["arena"] = Material::pat(Pattern::Checker, Color::hex(0x1e3f8a), Color::hex(0xd8b22f), 2.0f);
    t.floors["balcony"] = Material::pat(Pattern::WoodPlanks, Color::hex(0x8e6b4b), Color::hex(0x6a4c33), 1);
    t.floors["jury"] = Material::pat(Pattern::WoodPlanks, Color::hex(0xc9b08a), Color::hex(0x9b8061), 1);
    t.walls["*"] = Material::solid(Color::hex(0xe8dccb));
    t.walls["living"] = Material::pat(Pattern::Stripes, Color::hex(0xd9c7a8), Color::hex(0xcdb894), 0.5f);
    t.walls["kitchen"] = Material::solid(Color::hex(0xf0ebe2));
    t.walls["bedroom"] = Material::pat(Pattern::Stripes, Color::hex(0x8fa7c4), Color::hex(0x7f98b6), 0.35f);
    t.walls["havenot"] = Material::pat(Pattern::Stripes, Color::hex(0xb5c23a), Color::hex(0x2b2b2b), 0.25f);
    t.walls["diary"] = Material::pat(Pattern::Stripes, Color::hex(0x3b2f66), Color::hex(0x2c2350), 0.6f);
    t.walls["hoh"] = Material::pat(Pattern::Stripes, Color::hex(0x7d2333), Color::hex(0x6b1c2a), 0.5f);
    t.walls["hohlounge"] = t.walls["hoh"];
    t.walls["bathroom"] = Material::pat(Pattern::Tiles, Color::hex(0xf3f6f7), Color::hex(0xc5cfd3), 0.3f);
    t.walls["secret"] = Material::solid(Color::hex(0x3a4250));
    t.walls["control"] = Material::solid(Color::hex(0x33363d));
    t.walls["lounge"] = Material::pat(Pattern::Stripes, Color::hex(0xc4a26e), Color::hex(0xb8945e), 0.5f);
    t.walls["jury"] = Material::solid(Color::hex(0xe2d6c2));
    t.ceiling = Material::solid(Color::hex(0xf2efe9));
    t.exterior = Material::pat(Pattern::Stone, Color::hex(0xd6cfc4), Color::hex(0xa59d90), 1.2f);
    t.roof = Material::pat(Pattern::Tiles, Color::hex(0x4a4f57), Color::hex(0x33373d), 0.8f);
    t.trim = Material::solid(Color::hex(0x3d2c20));
    t.accent = Material::solid(Color::hex(0x2f7ee0));
    t.fabricA = Material::pat(Pattern::Fabric, Color::hex(0x2c4c7c), Color::hex(0x223b61), 1);
    t.fabricB = Material::pat(Pattern::Fabric, Color::hex(0xc9b37a), Color::hex(0xb09a62), 1);
    t.wood = Material::pat(Pattern::WoodPlanks, Color::hex(0x6e4a2e), Color::hex(0x4f331e), 0.5f);
    t.metal = Material::pat(Pattern::Metal, Color::hex(0xb9bec4), Color::hex(0x8f959c), 1); t.metal.specular = 0.6f;
    t.lawn = t.floors["yard"];
    t.water = Material::pat(Pattern::Water, Color::hex(0x2a8fd0), Color::hex(0x9fe3ff), 1); t.water.specular = 0.8f; t.water.emissive = 0.25f;
    t.stone = Material::pat(Pattern::Stone, Color::hex(0xbdb6aa), Color::hex(0x8f897e), 0.8f);
    return t;
}

Theme Theme::fromJson(const Json& j) {
    Theme t = defaultTheme();
    t.id = j.get("id").str(t.id); t.name = j.get("name").str(t.name);
    t.description = j.get("description").str(t.description);
    t.furnitureStyle = j.get("furnitureStyle").str(t.furnitureStyle);
    t.lightColor = parseColor(j.get("lightColor"), t.lightColor);
    for (auto& kv : j.get("floors").fields()) t.floors[kv.first] = parseMaterial(kv.second, t.floors["*"]);
    for (auto& kv : j.get("walls").fields()) t.walls[kv.first] = parseMaterial(kv.second, t.walls["*"]);
    t.ceiling = parseMaterial(j.get("ceiling"), t.ceiling);
    t.exterior = parseMaterial(j.get("exterior"), t.exterior);
    t.roof = parseMaterial(j.get("roof"), t.roof);
    t.trim = parseMaterial(j.get("trim"), t.trim);
    t.accent = parseMaterial(j.get("accent"), t.accent);
    t.fabricA = parseMaterial(j.get("fabricA"), t.fabricA);
    t.fabricB = parseMaterial(j.get("fabricB"), t.fabricB);
    t.wood = parseMaterial(j.get("wood"), t.wood);
    t.metal = parseMaterial(j.get("metal"), t.metal);
    t.water = parseMaterial(j.get("water"), t.water);
    t.stone = parseMaterial(j.get("stone"), t.stone);
    for (auto& kv : j.get("roomNames").fields()) t.roomNames[kv.first] = kv.second.str();
    return t;
}

Json Theme::toJson() const {
    Json j = Json::object();
    j["id"] = id; j["name"] = name; j["description"] = description; j["furnitureStyle"] = furnitureStyle;
    j["lightColor"] = colorHex(lightColor);
    Json f = Json::object(); for (auto& kv : floors) f[kv.first] = materialJson(kv.second); j["floors"] = f;
    Json w = Json::object(); for (auto& kv : walls) w[kv.first] = materialJson(kv.second); j["walls"] = w;
    j["ceiling"] = materialJson(ceiling); j["exterior"] = materialJson(exterior); j["roof"] = materialJson(roof);
    j["trim"] = materialJson(trim); j["accent"] = materialJson(accent); j["fabricA"] = materialJson(fabricA);
    j["fabricB"] = materialJson(fabricB); j["wood"] = materialJson(wood); j["metal"] = materialJson(metal);
    j["water"] = materialJson(water); j["stone"] = materialJson(stone);
    Json rn = Json::object(); for (auto& kv : roomNames) rn[kv.first] = kv.second; j["roomNames"] = rn;
    return j;
}

const Material& Theme::floorFor(const std::string& type) const {
    auto it = floors.find(type); return it != floors.end() ? it->second : floors.at("*");
}
const Material& Theme::wallFor(const std::string& type) const {
    auto it = walls.find(type); return it != walls.end() ? it->second : walls.at("*");
}

// ------------------------------------------------------------------ Furniture
void HouseBuilder::furnitureMetrics(Furniture& f) {
    struct Def { Vec3 size; bool blocks; };
    static const std::map<std::string, Def> defs = {
        {"sofa", {{2.2f, 0.85f, 0.9f}, true}}, {"armchair", {{0.95f, 0.9f, 0.9f}, true}},
        {"coffee_table", {{1.3f, 0.45f, 0.7f}, true}}, {"rug", {{3.2f, 0.01f, 2.2f}, false}},
        {"memory_wall", {{4.0f, 2.0f, 0.15f}, true}}, {"plant", {{0.5f, 1.4f, 0.5f}, true}},
        {"lamp", {{0.4f, 1.7f, 0.4f}, true}}, {"diary_chair", {{1.0f, 1.25f, 0.9f}, true}},
        {"kitchen_counter", {{6.0f, 0.92f, 0.65f}, true}}, {"stove", {{0.8f, 0.92f, 0.65f}, true}},
        {"fridge", {{0.9f, 2.0f, 0.75f}, true}}, {"island", {{2.6f, 0.92f, 1.1f}, true}},
        {"dining_table", {{3.6f, 0.76f, 1.2f}, true}}, {"shelf", {{3.0f, 2.0f, 0.45f}, true}},
        {"bed", {{1.4f, 0.6f, 2.1f}, true}}, {"cot", {{0.8f, 0.45f, 1.9f}, true}},
        {"wardrobe", {{1.6f, 2.1f, 0.6f}, true}}, {"shower", {{1.1f, 2.2f, 1.1f}, true}},
        {"sink", {{1.0f, 0.9f, 0.55f}, true}}, {"bookshelf", {{1.6f, 2.0f, 0.4f}, true}},
        {"tv_wall", {{2.4f, 1.4f, 0.12f}, true}}, {"console", {{4.0f, 1.0f, 1.0f}, true}},
        {"chess_table", {{0.8f, 0.75f, 0.8f}, true}}, {"hoh_bed", {{2.2f, 0.7f, 2.3f}, true}},
        {"lounger", {{0.7f, 0.45f, 1.9f}, true}}, {"hottub", {{2.9f, 0.9f, 2.9f}, true}},
        {"umbrella_table", {{1.1f, 0.75f, 1.1f}, true}}, {"bbq", {{2.2f, 0.95f, 0.75f}, true}},
        {"treadmill", {{0.8f, 1.4f, 1.8f}, true}}, {"weight_bench", {{0.6f, 0.5f, 1.6f}, true}},
        {"yoga_mat", {{0.7f, 0.02f, 1.8f}, false}},
    };
    auto it = defs.find(f.type);
    float customW = f.size.x;
    f.size = it != defs.end() ? it->second.size : Vec3(1, 1, 1);
    f.blocksNav = it != defs.end() ? it->second.blocks : true;
    if (customW > 0.01f) f.size.x = customW;
    Quat q = Quat::axisAngle({0, 1, 0}, f.yaw);
    auto local = [&](float x, float y, float z) { return f.pos + q.rotate(Vec3(x, y, z)); };
    auto addSeat = [&](float x, float y, float z, float yawOff, const char* pose) { f.seats.push_back({local(x, y, z), f.yaw + yawOff, pose}); };
    f.seats.clear();
    const std::string& t = f.type;
    if (t == "sofa") { for (int i = -1; i <= 1; i++) addSeat(i * 0.68f, 0.45f, 0.08f, 0, "sit"); }
    else if (t == "armchair" || t == "diary_chair") addSeat(0, 0.45f, 0.05f, 0, "sit");
    else if (t == "dining_table") {
        for (int i = 0; i < 4; i++) { float x = -1.2f + i * 0.8f; addSeat(x, 0.45f, -0.95f, 0, "sit"); addSeat(x, 0.45f, 0.95f, PI, "sit"); }
        addSeat(-2.15f, 0.45f, 0, PI * 0.5f, "sit"); addSeat(2.15f, 0.45f, 0, -PI * 0.5f, "sit");
    }
    else if (t == "bed" || t == "cot" || t == "lounger") addSeat(0, t == "cot" ? 0.45f : (t == "lounger" ? 0.45f : 0.6f), 0.1f, 0, "lie");
    else if (t == "hoh_bed") { addSeat(-0.5f, 0.7f, 0.1f, 0, "lie"); addSeat(0.5f, 0.7f, 0.1f, 0, "lie"); }
    else if (t == "kitchen_counter") { for (float x = -f.size.x / 2 + 0.8f; x < f.size.x / 2 - 0.5f; x += 1.6f) addSeat(x, 0, 0.75f, PI, "cook"); }
    else if (t == "stove" || t == "bbq") addSeat(0, 0, 0.75f, PI, "cook");
    else if (t == "fridge" || t == "sink" || t == "shelf") addSeat(0, 0, 0.8f, PI, "use");
    else if (t == "island") { for (int i = -1; i <= 1; i++) addSeat(i * 0.8f, 0.0f, 0.9f, PI, "eat"); for (int i = -1; i <= 1; i += 2) addSeat(i * 0.8f, 0.0f, -0.9f, 0, "eat"); }
    else if (t == "shower") addSeat(0, 0, 0, 0, "shower");
    else if (t == "chess_table") { addSeat(0, 0.45f, -0.75f, 0, "sit"); addSeat(0, 0.45f, 0.75f, PI, "sit"); }
    else if (t == "umbrella_table") { for (int i = 0; i < 4; i++) { float a = i * PI * 0.5f; addSeat(std::sin(a) * 0.95f, 0.45f, std::cos(a) * 0.95f, a + PI, "sit"); } }
    else if (t == "hottub") { for (int i = 0; i < 6; i++) { float a = i * PI / 3; addSeat(std::sin(a) * 1.05f, 0.1f, std::cos(a) * 1.05f, a + PI, "soak"); } }
    else if (t == "treadmill") addSeat(0, 0.15f, 0, PI, "run");
    else if (t == "weight_bench") addSeat(0, 0.0f, 0.95f, PI, "exercise");
    else if (t == "yoga_mat") addSeat(0, 0.0f, 0, 0, "exercise");
    else if (t == "console") { addSeat(-1, 0.45f, 0.9f, PI, "sit"); addSeat(1, 0.45f, 0.9f, PI, "sit"); }
}

namespace {
struct PartList {
    std::vector<std::pair<Material, Mesh>>& parts;
    Mat4 base;
    void box(const Material& m, Vec3 c, Vec3 s) { parts.push_back({m, geo::box(s)}); transformLast(Mat4::translate(c)); }
    void cyl(const Material& m, Vec3 c, float r0, float r1, float h, int sides = 10) { parts.push_back({m, geo::cylinder(r0, r1, h, sides)}); transformLast(Mat4::translate(c)); }
    void sph(const Material& m, Vec3 c, Vec3 r) { parts.push_back({m, geo::ellipsoid(r, 10, 6)}); transformLast(Mat4::translate(c)); }
    void transformLast(const Mat4& local) {
        Mesh out; out.append(parts.back().second, base * local); parts.back().second = out;
    }
};
}

Mesh HouseBuilder::furnitureMesh(const Furniture& f, const Theme& th, std::vector<std::pair<Material, Mesh>>& parts) {
    PartList p{parts, Mat4::translate(f.pos) * Mat4::rotateY(f.yaw)};
    const std::string& t = f.type;
    const Vec3 s = f.size;
    bool royal = th.furnitureStyle == "royal";
    Material frame = royal ? Material::solid(Color::hex(0xc9a227)) : th.wood;
    if (royal) frame.specular = 0.5f;
    Material cushion = th.fabricA, cushion2 = th.fabricB;
    Material white = Material::solid(Color::hex(0xf4f4f2)), dark = Material::solid(Color::hex(0x202226));
    if (t == "sofa") {
        p.box(cushion, {0, 0.22f, 0}, {s.x, 0.44f, s.z});
        p.box(cushion, {0, 0.6f, -s.z / 2 + 0.12f}, {s.x, 0.7f, 0.24f});
        p.box(cushion2, {-s.x / 2 + 0.1f, 0.5f, 0}, {0.2f, 0.4f, s.z});
        p.box(cushion2, {s.x / 2 - 0.1f, 0.5f, 0}, {0.2f, 0.4f, s.z});
        for (int i = -1; i <= 1; i++) p.box(cushion2, {i * 0.68f, 0.48f, 0.05f}, {0.62f, 0.1f, 0.6f});
    } else if (t == "armchair") {
        p.box(cushion, {0, 0.22f, 0}, {s.x, 0.44f, s.z});
        p.box(cushion, {0, 0.65f, -s.z / 2 + 0.1f}, {s.x, 0.8f, 0.2f});
        p.box(cushion2, {-s.x / 2 + 0.08f, 0.5f, 0}, {0.16f, 0.36f, s.z});
        p.box(cushion2, {s.x / 2 - 0.08f, 0.5f, 0}, {0.16f, 0.36f, s.z});
    } else if (t == "diary_chair") {
        Material dc = royal ? Material::solid(Color::hex(0x8a1c2b)) : Material::solid(Color::hex(0x2f7ee0));
        dc.specular = 0.4f;
        p.box(dc, {0, 0.22f, 0}, {s.x, 0.44f, s.z});
        p.sph(dc, {0, 0.9f, -0.35f}, {0.55f, 0.55f, 0.18f});
        p.box(frame, {-0.48f, 0.55f, 0}, {0.08f, 0.3f, 0.8f});
        p.box(frame, {0.48f, 0.55f, 0}, {0.08f, 0.3f, 0.8f});
        Material logo = Material::solid(Color::hex(0x9fd3ff)); logo.emissive = 1; logo.unlit = true;
        p.parts.push_back({logo, geo::torus(0.5f, 0.04f, 20, 5)});
        p.transformLast(Mat4::translate({0, 1.9f, -0.42f}) * Mat4::rotate(Quat::axisAngle({1, 0, 0}, PI / 2)));
    } else if (t == "coffee_table") {
        p.box(royal ? frame : Material::solid(Color::hex(0x2a2a2a)), {0, 0.42f, 0}, {s.x, 0.06f, s.z});
        p.box(frame, {0, 0.2f, 0}, {s.x * 0.8f, 0.36f, s.z * 0.7f});
    } else if (t == "rug") {
        p.box(Material::pat(Pattern::Fabric, th.accent.base * 0.7f, th.accent.base * 0.5f), {0, 0.005f, 0}, {s.x, 0.01f, s.z});
    } else if (t == "memory_wall") {
        p.box(dark, {0, 1.4f, 0}, {s.x, 2.0f, 0.1f});
        for (int r = 0; r < 2; r++)
            for (int c = 0; c < 8; c++) {
                Material scr = Material::pat(Pattern::Screen, Color::hex(0x2a3f66), Color::hex(0x5d86c9));
                scr.emissive = 0.9f; scr.unlit = true;
                p.box(scr, {-1.75f + c * 0.5f, 1.85f - r * 0.75f, 0.06f}, {0.42f, 0.6f, 0.02f});
            }
    } else if (t == "plant") {
        p.cyl(Material::solid(Color::hex(0x7a5a3a)), {0, 0, 0}, 0.22f, 0.26f, 0.45f);
        p.sph(Material::pat(Pattern::Grass, Color::hex(0x3f7d34), Color::hex(0x255a20)), {0, 0.95f, 0}, {0.35f, 0.55f, 0.35f});
    } else if (t == "lamp") {
        p.cyl(th.metal, {0, 0, 0}, 0.18f, 0.18f, 0.04f);
        p.cyl(th.metal, {0, 0.04f, 0}, 0.02f, 0.02f, 1.4f, 6);
        Material shade = Material::solid(Color::hex(0xfff1cc)); shade.emissive = 0.8f;
        p.cyl(shade, {0, 1.35f, 0}, 0.22f, 0.14f, 0.3f);
    } else if (t == "kitchen_counter") {
        p.box(Material::solid(royal ? Color::hex(0x5a2a1a) : Color::hex(0x3a4a5c)), {0, 0.43f, 0}, {s.x, 0.86f, s.z});
        Material top = Material::pat(Pattern::Marble, Color::hex(0xf2f0ea), Color::hex(0x8c8c8c)); top.specular = 0.5f;
        p.box(top, {0, 0.89f, 0.02f}, {s.x + 0.04f, 0.05f, s.z + 0.04f});
        p.box(th.metal, {s.x * 0.2f, 0.9f, 0.05f}, {0.6f, 0.04f, 0.4f});
        p.box(Material::solid(royal ? Color::hex(0x5a2a1a) : Color::hex(0x3a4a5c)), {0, 2.0f, -0.12f}, {s.x, 0.7f, 0.38f});
    } else if (t == "stove") {
        p.box(th.metal, {0, 0.44f, 0}, {s.x, 0.88f, s.z});
        p.box(dark, {0, 0.89f, 0}, {s.x - 0.05f, 0.03f, s.z - 0.05f});
    } else if (t == "fridge") {
        p.box(th.metal, {0, s.y / 2, 0}, {s.x, s.y, s.z});
        p.box(dark, {0.3f, 1.2f, s.z / 2 + 0.02f}, {0.04f, 0.5f, 0.04f});
    } else if (t == "island") {
        p.box(Material::solid(Color::hex(0x2c3440)), {0, 0.44f, 0}, {s.x, 0.88f, s.z - 0.2f});
        Material top = Material::pat(Pattern::Marble, Color::hex(0xf2f0ea), Color::hex(0x8c8c8c)); top.specular = 0.5f;
        p.box(top, {0, 0.9f, 0}, {s.x + 0.1f, 0.05f, s.z});
    } else if (t == "dining_table") {
        p.box(frame, {0, 0.73f, 0}, {s.x, 0.06f, s.z});
        for (int i = -1; i <= 1; i += 2) for (int k = -1; k <= 1; k += 2) p.box(frame, {i * (s.x / 2 - 0.15f), 0.35f, k * (s.z / 2 - 0.15f)}, {0.08f, 0.7f, 0.08f});
        for (int i = 0; i < 4; i++) {
            float x = -1.2f + i * 0.8f;
            for (int k = -1; k <= 1; k += 2) {
                p.box(cushion, {x, 0.42f, k * 0.95f}, {0.45f, 0.06f, 0.45f});
                p.box(frame, {x, 0.2f, k * 0.95f}, {0.38f, 0.4f, 0.38f});
                p.box(frame, {x, 0.75f, k * 1.17f}, {0.45f, 0.6f, 0.05f});
            }
        }
        for (int k = -1; k <= 1; k += 2) {
            p.box(cushion, {k * 2.15f, 0.42f, 0}, {0.45f, 0.06f, 0.45f});
            p.box(frame, {k * 2.15f, 0.2f, 0}, {0.38f, 0.4f, 0.38f});
        }
    } else if (t == "shelf" || t == "bookshelf") {
        p.box(th.wood, {0, s.y / 2, 0}, {s.x, s.y, s.z});
        for (int i = 0; i < 4; i++) {
            Material itm = Material::pat(Pattern::Stripes, Color::hex(0xc0392b), Color::hex(0x2e86c1), 0.12f);
            p.box(itm, {0, 0.35f + i * 0.45f, 0.05f}, {s.x - 0.15f, 0.3f, s.z - 0.05f});
        }
    } else if (t == "bed" || t == "hoh_bed" || t == "cot") {
        Material frameM = t == "cot" ? th.metal : frame;
        Material sheet = t == "hoh_bed" ? Material::pat(Pattern::Fabric, Color::hex(0xd4af37), Color::hex(0xb08f2a)) :
                         t == "cot" ? Material::solid(Color::hex(0x7c8a3a)) : Material::pat(Pattern::Fabric, Color::hex(0xeae6df), Color::hex(0xd6d0c4));
        float h = s.y;
        p.box(frameM, {0, h * 0.35f, 0}, {s.x, h * 0.7f, s.z});
        p.box(sheet, {0, h * 0.85f, 0.05f}, {s.x - 0.05f, h * 0.3f, s.z - 0.15f});
        if (t != "cot") {
            p.box(white, {0, h + 0.05f, -s.z / 2 + 0.3f}, {s.x * 0.7f, 0.12f, 0.35f});
            p.box(frameM, {0, h + 0.35f, -s.z / 2 + 0.04f}, {s.x, 0.9f, 0.08f});
        }
    } else if (t == "wardrobe") {
        p.box(th.wood, {0, s.y / 2, 0}, {s.x, s.y, s.z});
        p.box(dark, {0, s.y / 2, s.z / 2 + 0.005f}, {0.02f, s.y - 0.1f, 0.01f});
    } else if (t == "shower") {
        Material glass = Material::solid(Color(0.75f, 0.88f, 0.95f)); glass.specular = 0.9f;
        p.box(Material::solid(Color::hex(0xe8eef0)), {0, 0.05f, 0}, {s.x, 0.1f, s.z});
        p.box(glass, {0, 1.1f, s.z / 2}, {s.x, 2.0f, 0.04f});   // frosted privacy glass
        p.cyl(th.metal, {0, 2.0f, -s.z / 2 + 0.1f}, 0.08f, 0.12f, 0.08f);
    } else if (t == "sink") {
        p.box(white, {0, 0.43f, 0}, {s.x, 0.86f, s.z});
        p.box(th.metal, {0, 0.88f, 0}, {s.x * 0.6f, 0.04f, s.z * 0.6f});
        Material mirror = Material::solid(Color(0.7f, 0.8f, 0.85f)); mirror.specular = 1; mirror.emissive = 0.2f;
        p.box(mirror, {0, 1.6f, -s.z / 2 + 0.02f}, {s.x * 0.8f, 0.9f, 0.03f});
    } else if (t == "tv_wall") {
        Material scr = Material::pat(Pattern::Screen, Color::hex(0x10335a), Color::hex(0x3a78c0)); scr.emissive = 1; scr.unlit = true;
        p.box(dark, {0, 1.5f, 0}, {s.x, s.y, 0.08f});
        p.box(scr, {0, 1.5f, 0.05f}, {s.x - 0.1f, s.y - 0.1f, 0.02f});
    } else if (t == "console") {
        p.box(dark, {0, 0.45f, 0}, {s.x, 0.9f, s.z});
        Material scr = Material::pat(Pattern::Screen, Color::hex(0x0d2a10), Color::hex(0x35c24a)); scr.emissive = 1; scr.unlit = true;
        for (int i = -2; i <= 2; i++) p.box(scr, {i * 0.8f, 1.3f, -0.3f}, {0.7f, 0.45f, 0.04f});
    } else if (t == "chess_table") {
        p.box(Material::pat(Pattern::Checker, Color::hex(0xf0e6d2), Color::hex(0x2b2118), 0.1f), {0, 0.73f, 0}, {0.8f, 0.04f, 0.8f});
        p.cyl(frame, {0, 0, 0}, 0.1f, 0.06f, 0.72f, 8);
        for (int k = -1; k <= 1; k += 2) { p.box(cushion, {0, 0.42f, k * 0.75f}, {0.45f, 0.06f, 0.45f}); p.box(frame, {0, 0.2f, k * 0.75f}, {0.36f, 0.4f, 0.36f}); }
    } else if (t == "lounger") {
        p.box(white, {0, 0.3f, 0.1f}, {s.x, 0.12f, s.z - 0.4f});
        p.box(white, {0, 0.5f, -s.z / 2 + 0.25f}, {s.x, 0.5f, 0.12f});
        p.box(th.metal, {0, 0.12f, 0}, {s.x - 0.1f, 0.24f, s.z - 0.2f});
    } else if (t == "hottub") {
        p.cyl(th.stone, {0, 0, 0}, 1.45f, 1.45f, 0.75f, 18);
        Material w = th.water; w.emissive = 0.4f;
        p.parts.push_back({w, geo::disc(1.25f, 18)}); p.transformLast(Mat4::translate({0, 0.78f, 0}));
    } else if (t == "umbrella_table") {
        p.cyl(white, {0, 0.72f, 0}, 0.55f, 0.55f, 0.04f, 14);
        p.cyl(th.metal, {0, 0, 0}, 0.04f, 0.04f, 2.3f, 6);
        p.cyl(th.accent, {0, 2.0f, 0}, 1.4f, 0.05f, 0.45f, 12);
        for (int i = 0; i < 4; i++) { float a = i * PI * 0.5f; p.box(th.metal, {std::sin(a) * 0.95f, 0.22f, std::cos(a) * 0.95f}, {0.4f, 0.44f, 0.4f}); }
    } else if (t == "bbq") {
        p.box(th.stone, {0, 0.44f, 0}, {s.x, 0.88f, s.z});
        p.box(th.metal, {0.3f, 0.95f, 0}, {0.9f, 0.1f, 0.55f});
    } else if (t == "treadmill") {
        p.box(dark, {0, 0.1f, 0}, {s.x, 0.2f, s.z});
        p.box(th.metal, {0, 0.75f, -s.z / 2 + 0.1f}, {s.x, 1.3f, 0.1f});
    } else if (t == "weight_bench") {
        p.box(dark, {0, 0.45f, 0}, {0.35f, 0.08f, s.z});
        p.box(th.metal, {0, 0.22f, 0}, {0.1f, 0.44f, s.z - 0.2f});
        p.cyl(th.metal, {-0.8f, 1.0f, -0.6f}, 0.02f, 0.02f, 0.01f);
        p.box(th.metal, {0, 1.0f, -0.6f}, {1.6f, 0.03f, 0.03f});
        p.cyl(dark, {-0.75f, 0.85f, -0.6f}, 0.16f, 0.16f, 0.3f, 10);
        p.cyl(dark, {0.75f, 0.85f, -0.6f}, 0.16f, 0.16f, 0.3f, 10);
    } else if (t == "yoga_mat") {
        p.box(th.accent, {0, 0.01f, 0}, {s.x, 0.02f, s.z});
    } else {
        p.box(th.wood, {0, s.y / 2, 0}, s);
    }
    return Mesh();
}

// ------------------------------------------------------------------ Builder
namespace {
struct Batcher {
    HouseGeometry& out;
    std::map<std::string, size_t> index;
    static std::string key(const Material& m, int level, bool shadowOnly) {
        char b[256];
        snprintf(b, sizeof b, "%d|%d|%.3f %.3f %.3f|%.3f %.3f %.3f|%d|%.2f|%.2f|%.2f|%d|%d", level, shadowOnly, m.base.r, m.base.g, m.base.b,
                 m.secondary.r, m.secondary.g, m.secondary.b, int(m.pattern), m.patternScale, m.specular, m.emissive, m.unlit, m.doubleSided);
        return b;
    }
    Mesh& get(const Material& m, int level, bool shadowOnly = false) {
        std::string k = key(m, level, shadowOnly);
        auto it = index.find(k);
        if (it == index.end()) {
            index[k] = out.batches.size();
            HouseGeometry::Batch b; b.mat = m; b.level = level; b.shadowOnly = shadowOnly;
            out.batches.push_back(b);
            return out.batches.back().mesh;
        }
        return out.batches[it->second].mesh;
    }
    void box(const Material& m, int level, const Vec3& mn, const Vec3& mx) {
        if (mx.x - mn.x < 1e-3f || mx.y - mn.y < 1e-3f || mx.z - mn.z < 1e-3f) return;
        get(m, level).append(geo::boxMinMax(mn, mx), Mat4());
    }
    void quadDown(const Material& m, int level, float x0, float z0, float x1, float z1, float y) {
        Mesh q = geo::plane(x1 - x0, z1 - z0);
        for (auto& v : q.verts) v.normal = {0, -1, 0};
        for (size_t i = 0; i < q.idx.size(); i += 3) std::swap(q.idx[i + 1], q.idx[i + 2]);
        get(m, level).append(q, Mat4::translate({(x0 + x1) / 2, y, (z0 + z1) / 2}));
    }
    void quadUp(const Material& m, int level, float x0, float z0, float x1, float z1, float y) {
        get(m, level).append(geo::plane(x1 - x0, z1 - z0), Mat4::translate({(x0 + x1) / 2, y, (z0 + z1) / 2}));
    }
};
}

void HouseBuilder::build(const HouseDef& def, const Theme& th, HouseGeometry& out) {
    out = HouseGeometry();
    Batcher B{out};
    const float WT = 0.09f; // half wall thickness (each room builds its own inner skin)
    // Site ground
    {
        Material ground = Material::pat(Pattern::Grass, Color::hex(0x3e7a30), Color::hex(0x2a5c22));
        B.quadUp(ground, 0, def.site.mn.x - 30, def.site.mn.z - 30, def.site.mx.x + 30, def.site.mx.z + 30, -0.02f);
        Material path = Material::pat(Pattern::Tiles, Color::hex(0xbfb8ab), Color::hex(0x8f897e), 0.9f);
        B.quadUp(path, 0, 13.5f, -6.f, 16.5f, 0.f, -0.005f);
    }
    for (auto& rm : def.rooms) {
        float y = def.levelY(rm.level);
        float h = 3.f;
        for (auto& l : def.levels) if (l.level == rm.level) h = l.height;
        const std::string typeKey = rm.style.empty() ? rm.type : rm.style;
        if (rm.type == "pool") {
            // Pool basin: water surface slightly below ground, coping stones around.
            float depth = 1.4f;
            Material tile = Material::pat(Pattern::Tiles, Color::hex(0x5ab0dc), Color::hex(0x2f7fae), 0.3f);
            B.box(tile, 0, {rm.x0, -depth - 0.1f, rm.z0}, {rm.x1, -depth, rm.z1});
            B.box(tile, 0, {rm.x0 - 0.1f, -depth, rm.z0 - 0.1f}, {rm.x0, -0.05f, rm.z1 + 0.1f});
            B.box(tile, 0, {rm.x1, -depth, rm.z0 - 0.1f}, {rm.x1 + 0.1f, -0.05f, rm.z1 + 0.1f});
            B.box(tile, 0, {rm.x0, -depth, rm.z0 - 0.1f}, {rm.x1, -0.05f, rm.z0});
            B.box(tile, 0, {rm.x0, -depth, rm.z1}, {rm.x1, -0.05f, rm.z1 + 0.1f});
            B.quadUp(th.water, 0, rm.x0, rm.z0, rm.x1, rm.z1, -0.18f);
            Material coping = th.stone;
            B.box(coping, 0, {rm.x0 - 0.6f, -0.05f, rm.z0 - 0.6f}, {rm.x1 + 0.6f, 0.03f, rm.z0 - 0.1f});
            B.box(coping, 0, {rm.x0 - 0.6f, -0.05f, rm.z1 + 0.1f}, {rm.x1 + 0.6f, 0.03f, rm.z1 + 0.6f});
            B.box(coping, 0, {rm.x0 - 0.6f, -0.05f, rm.z0 - 0.1f}, {rm.x0 - 0.1f, 0.03f, rm.z1 + 0.1f});
            B.box(coping, 0, {rm.x1 + 0.1f, -0.05f, rm.z0 - 0.1f}, {rm.x1 + 0.6f, 0.03f, rm.z1 + 0.1f});
            continue;
        }
        // Floor slab
        Material floorM = th.floorFor(typeKey);
        if (rm.type == "yard") {
            B.quadUp(floorM, rm.level, rm.x0, rm.z0, rm.x1, rm.z1, y + 0.0f);
        } else {
            float slabBottom = rm.level > 0 ? y - 0.2f : y - 0.12f;
            // Stairwell opening if a staircase arrives in this room.
            bool hole = false; float hx0 = 0, hx1 = 0, hz0 = 0, hz1 = 0;
            for (auto& st : def.stairs) {
                if (st.to != rm.id) continue;
                Vec2 d = st.end - st.start;
                bool alongZ = std::fabs(d.y) > std::fabs(d.x);
                hx0 = alongZ ? st.start.x - st.width / 2 : std::min(st.start.x, st.end.x);
                hx1 = alongZ ? st.start.x + st.width / 2 : std::max(st.start.x, st.end.x);
                hz0 = alongZ ? std::min(st.start.y, st.end.y) : st.start.y - st.width / 2;
                hz1 = alongZ ? std::max(st.start.y, st.end.y) : st.start.y + st.width / 2;
                hole = true;
            }
            if (!hole) B.box(floorM, rm.level, {rm.x0, slabBottom, rm.z0}, {rm.x1, y, rm.z1});
            else {
                B.box(floorM, rm.level, {rm.x0, slabBottom, rm.z0}, {rm.x1, y, hz0});
                B.box(floorM, rm.level, {rm.x0, slabBottom, hz1}, {rm.x1, y, rm.z1});
                B.box(floorM, rm.level, {rm.x0, slabBottom, hz0}, {hx0, y, hz1});
                B.box(floorM, rm.level, {hx1, slabBottom, hz0}, {rm.x1, y, hz1});
                Material rail = Material::solid(Color(0.7f, 0.82f, 0.9f)); rail.specular = 0.8f;
                B.box(rail, rm.level, {hx1, y, hz0}, {hx1 + 0.04f, y + 1.0f, hz1});
                B.box(rail, rm.level, {hx0, y, hz0 - 0.04f}, {hx1, y + 1.0f, hz0});
            }
        }
        if (rm.outdoor) {
            if (rm.type == "balcony") {
                Material rail = Material::solid(Color(0.75f, 0.85f, 0.9f)); rail.specular = 0.8f;
                B.box(rail, rm.level, {rm.x0, y, rm.z1 - 0.05f}, {rm.x1, y + 1.05f, rm.z1});
                B.box(rail, rm.level, {rm.x0, y, rm.z0 + 3 - 3}, {rm.x0 + 0.05f, y + 1.05f, rm.z1});
                B.box(rail, rm.level, {rm.x1 - 0.05f, y, rm.z0}, {rm.x1, y + 1.05f, rm.z1});
                B.box(th.exterior, rm.level, {rm.x0, y - 0.35f, rm.z0}, {rm.x1, y - 0.12f, rm.z1});
            }
            if (rm.type == "yard" || rm.type == "arena") {
                // Perimeter fence with gaps for doors.
                Material fence = rm.type == "arena" ? Material::solid(Color::hex(0x1b2a4a)) : Material::pat(Pattern::WoodPlanks, Color::hex(0x8a6a4a), Color::hex(0x6b4f35), 0.6f);
                float fh = rm.type == "arena" ? 3.0f : 2.6f;
                auto fenceSeg = [&](float ax, float az, float bx, float bz) {
                    std::vector<std::pair<float, float>> gaps;
                    bool alongX = std::fabs(az - bz) < 0.01f;
                    for (auto& d : def.doors) {
                        if (d.level != rm.level) continue;
                        if (alongX && std::fabs(d.z - az) < 0.3f && d.x > std::min(ax, bx) && d.x < std::max(ax, bx)) gaps.push_back({d.x - d.width / 2, d.x + d.width / 2});
                        if (!alongX && std::fabs(d.x - ax) < 0.3f && d.z > std::min(az, bz) && d.z < std::max(az, bz)) gaps.push_back({d.z - d.width / 2, d.z + d.width / 2});
                    }
                    std::sort(gaps.begin(), gaps.end());
                    float lo = alongX ? std::min(ax, bx) : std::min(az, bz), hi = alongX ? std::max(ax, bx) : std::max(az, bz);
                    float cur = lo;
                    auto emit = [&](float s0, float s1) {
                        if (s1 - s0 < 0.01f) return;
                        if (alongX) B.box(fence, rm.level, {s0, y, az - 0.06f}, {s1, y + fh, az + 0.06f});
                        else B.box(fence, rm.level, {ax - 0.06f, y, s0}, {ax + 0.06f, y + fh, s1});
                    };
                    for (auto& g : gaps) { emit(cur, g.first); cur = std::max(cur, g.second); }
                    emit(cur, hi);
                };
                if (rm.type == "yard") {
                    fenceSeg(rm.x0, rm.z0, rm.x0, rm.z1); fenceSeg(rm.x1, rm.z0, rm.x1, rm.z1); fenceSeg(rm.x0, rm.z1, rm.x1, rm.z1);
                } else {
                    fenceSeg(rm.x0, rm.z0, rm.x1, rm.z0); fenceSeg(rm.x0, rm.z1, rm.x1, rm.z1);
                    fenceSeg(rm.x0, rm.z0, rm.x0, rm.z1); fenceSeg(rm.x1, rm.z0, rm.x1, rm.z1);
                    // Spotlight towers
                    for (int i = 0; i < 4; i++) {
                        float x = (i & 1) ? rm.x1 - 0.5f : rm.x0 + 0.5f, z = (i & 2) ? rm.z1 - 0.5f : rm.z0 + 0.5f;
                        B.box(th.metal, 0, {x - 0.15f, 0, z - 0.15f}, {x + 0.15f, 7.f, z + 0.15f});
                        out.lights.push_back({{x, 7.f, z}, {1, 1, 1}, 26.f, 0.7f});
                    }
                }
            }
            continue;
        }
        // Walls: each edge split around doors.
        Material wallM = th.wallFor(typeKey);
        struct Edge { float ax, az, bx, bz; bool alongX; };
        Edge edges[4] = {{rm.x0, rm.z0, rm.x1, rm.z0, true}, {rm.x0, rm.z1, rm.x1, rm.z1, true},
                         {rm.x0, rm.z0, rm.x0, rm.z1, false}, {rm.x1, rm.z0, rm.x1, rm.z1, false}};
        float doorH = 2.2f;
        for (auto& e : edges) {
            std::vector<std::pair<float, float>> gaps;
            for (auto& d : def.doors) {
                if (d.level != rm.level || (d.a != rm.id && d.b != rm.id)) continue;
                if (e.alongX && std::fabs(d.z - e.az) < 0.2f && d.x >= e.ax - 0.01f && d.x <= e.bx + 0.01f) gaps.push_back({d.x - d.width / 2, d.x + d.width / 2});
                if (!e.alongX && std::fabs(d.x - e.ax) < 0.2f && d.z >= e.az - 0.01f && d.z <= e.bz + 0.01f) gaps.push_back({d.z - d.width / 2, d.z + d.width / 2});
            }
            // Stairwell side openings are not needed (stairs are inside stairhall).
            std::sort(gaps.begin(), gaps.end());
            float lo = e.alongX ? e.ax : e.az, hi = e.alongX ? e.bx : e.bz;
            // inward offset: walls sit inside the room rect
            float inward = 0;
            if (e.alongX) inward = (std::fabs(e.az - rm.z0) < 1e-3f) ? 1.f : -1.f;
            else inward = (std::fabs(e.ax - rm.x0) < 1e-3f) ? 1.f : -1.f;
            float c = e.alongX ? e.az : e.ax;
            float w0 = std::min(c, c + inward * WT), w1 = std::max(c, c + inward * WT);
            auto seg = [&](float s0, float s1, float y0, float y1) {
                if (s1 - s0 < 0.01f) return;
                if (e.alongX) B.box(wallM, rm.level, {s0, y0, w0}, {s1, y1, w1});
                else B.box(wallM, rm.level, {w0, y0, s0}, {w1, y1, s1});
            };
            float cur = lo;
            for (auto& g : gaps) {
                seg(cur, g.first, y, y + h);
                seg(std::max(lo, g.first), std::min(hi, g.second), y + doorH, y + h); // lintel
                cur = std::max(cur, g.second);
            }
            seg(cur, hi, y, y + h);
            // Baseboard trim
            if (e.alongX) B.box(th.trim, rm.level, {lo, y, std::min(w0, w1) - (inward > 0 ? 0 : 0.02f)}, {hi, y + 0.1f, std::max(w0, w1) + (inward > 0 ? 0.02f : 0)});
        }
        // Ceiling (visible from below only) and exterior roof cap.
        bool hasUpper = false;
        for (auto& r2 : def.rooms) if (r2.level == rm.level + 1 && !r2.outdoor && r2.x0 < rm.x1 && r2.x1 > rm.x0 && r2.z0 < rm.z1 && r2.z1 > rm.z0) hasUpper = true;
        if (rm.type == "stairs") hasUpper = true;
        if (!hasUpper) {
            B.quadDown(th.ceiling, rm.level, rm.x0, rm.z0, rm.x1, rm.z1, y + h - 0.001f);
            B.box(th.roof, rm.level + 5, {rm.x0 - 0.1f, y + h, rm.z0 - 0.1f}, {rm.x1 + 0.1f, y + h + 0.25f, rm.z1 + 0.1f});
            out.roofs.push_back(AABB({rm.x0, -5, rm.z0}, {rm.x1, y + h, rm.z1}));
        }
        // Room light (bounded to the room so it does not leak through walls)
        PointLight L;
        L.pos = {(rm.x0 + rm.x1) / 2, y + h - 0.4f, (rm.z0 + rm.z1) / 2};
        L.color = th.lightColor;
        float span = std::max(rm.x1 - rm.x0, rm.z1 - rm.z0);
        L.radius = std::max(5.f, span * 0.85f);
        L.intensity = rm.type == "diary" ? 1.4f : 1.0f;
        L.bounded = true; L.bounds = AABB({rm.x0 - 0.2f, y - 0.3f, rm.z0 - 0.2f}, {rm.x1 + 0.2f, y + h + 0.1f, rm.z1 + 0.2f});
        if (rm.type == "havenot") L.color = Color(0.9f, 1.0f, 0.6f);
        if (rm.type == "diary") L.color = Color(0.85f, 0.85f, 1.0f);
        out.lights.push_back(L);
        if (span > 9.f) { // large rooms get a second fixture
            PointLight L2 = L;
            if (rm.x1 - rm.x0 > rm.z1 - rm.z0) { L.pos.x = rm.x0 + (rm.x1 - rm.x0) * 0.28f; L2.pos.x = rm.x0 + (rm.x1 - rm.x0) * 0.72f; }
            else { L.pos.z = rm.z0 + (rm.z1 - rm.z0) * 0.28f; L2.pos.z = rm.z0 + (rm.z1 - rm.z0) * 0.72f; }
            out.lights.back() = L; L2.radius = L.radius * 0.8f; L.radius *= 0.8f; out.lights.back().radius = L.radius;
            out.lights.push_back(L2);
        }
    }
    // Clamp light influence to room bounds: encoded by renderer using light radius; store room boxes per light.
    // Stairs: steps plus side stringers.
    for (auto& st : def.stairs) {
        const Room* low = def.room(st.from); const Room* high = def.room(st.to);
        float y0 = low ? def.levelY(low->level) : 0, y1 = high ? def.levelY(high->level) : 3.2f;
        Vec2 d = st.end - st.start; float len = d.length();
        int steps = std::max(4, int((y1 - y0) / 0.18f));
        bool alongZ = std::fabs(d.y) > std::fabs(d.x);
        for (int i = 0; i < steps; i++) {
            float t0 = float(i) / steps, t1 = float(i + 1) / steps;
            float sy = y0 + (y1 - y0) * t1;
            Vec2 a = st.start + d * t0, b = st.start + d * t1;
            Vec3 mn, mx;
            if (alongZ) { mn = {a.x - st.width / 2, y0, std::min(a.y, b.y)}; mx = {a.x + st.width / 2, sy, std::max(a.y, b.y)}; }
            else { mn = {std::min(a.x, b.x), y0, a.y - st.width / 2}; mx = {std::max(a.x, b.x), sy, a.y + st.width / 2}; }
            B.box(i % 2 ? th.wood : th.trim, 0, mn, mx);
        }
        (void)len;
        // Glass railing on the open side
        Material rail = Material::solid(Color(0.7f, 0.82f, 0.9f)); rail.specular = 0.8f;
        if (alongZ) B.box(rail, 0, {st.start.x + st.width / 2, y0, std::min(st.start.y, st.end.y)}, {st.start.x + st.width / 2 + 0.04f, y1 + 1.0f, std::max(st.start.y, st.end.y)});
    }
    // Doors (visual panels that swing open when someone approaches).
    for (size_t i = 0; i < def.doors.size(); i++) {
        const Door& d = def.doors[i];
        if (d.width > 2.1f || d.b == "arena" || d.a == "arena") continue; // wide openings have no panel
        HouseGeometry::DoorVisual dv;
        dv.doorIndex = (int)i; dv.level = d.level; dv.width = d.width;
        float y = def.levelY(d.level);
        if (d.vertical) { dv.hinge = {d.x, y, d.z - d.width / 2}; dv.closedYaw = 0; }
        else { dv.hinge = {d.x - d.width / 2, y, d.z}; dv.closedYaw = PI / 2; }
        dv.panel = geo::boxMinMax({-0.03f, 0, 0}, {0.03f, 2.15f, d.width});
        dv.mat = d.hidden ? th.wallFor("storage") : th.trim;
        if (d.b == "outside") dv.mat = Material::solid(Color::hex(0x7a1f1f));
        out.doors.push_back(dv);
    }
    // Furniture
    for (auto& f : def.furniture) {
        const Room* rm = def.room(f.room);
        int level = rm ? rm->level : 0;
        std::vector<std::pair<Material, Mesh>> parts;
        furnitureMesh(f, th, parts);
        for (auto& pm : parts) B.get(pm.first, level).append(pm.second, Mat4());
        if (f.type == "lamp") out.lights.push_back({f.pos + Vec3(0, 1.4f, 0), {1, 0.85f, 0.6f}, 3.5f, 0.6f});
    }
    for (auto& b : out.batches) b.mesh.computeBounds();
    ZLOG_I("House '%s' built: %zu batches, %zu triangles, %zu lights", def.name.c_str(), out.batches.size(), out.triangleCount(), out.lights.size());
}

// ------------------------------------------------------------------ NavGrid
void NavGrid::markRect(int level, float x0, float z0, float x1, float z1, uint8_t v) {
    int cx0 = std::max(0, (int)std::floor((x0 - ox_) / CELL)), cz0 = std::max(0, (int)std::floor((z0 - oz_) / CELL));
    int cx1 = std::min(w_ - 1, (int)std::ceil((x1 - ox_) / CELL) - 1), cz1 = std::min(d_ - 1, (int)std::ceil((z1 - oz_) / CELL) - 1);
    for (int z = cz0; z <= cz1; z++)
        for (int x = cx0; x <= cx1; x++) {
            float cx = ox_ + (x + 0.5f) * CELL, cz = oz_ + (z + 0.5f) * CELL;
            if (cx >= x0 && cx <= x1 && cz >= z0 && cz <= z1) cells_[level][idx(x, z)] = v;
        }
}

void NavGrid::build(const HouseDef& h, float r) {
    ox_ = h.site.mn.x; oz_ = h.site.mn.z;
    w_ = int((h.site.mx.x - h.site.mn.x) / CELL) + 1;
    d_ = int((h.site.mx.z - h.site.mn.z) / CELL) + 1;
    int nLevels = 1;
    for (auto& l : h.levels) nLevels = std::max(nLevels, l.level + 1);
    cells_.assign(nLevels, std::vector<uint8_t>(size_t(w_) * d_, 0));
    levelY_.assign(nLevels, 0);
    for (auto& l : h.levels) levelY_[l.level] = l.y;
    const float WT = 0.09f;
    // Rooms (indoor rooms inset by wall + radius).
    for (auto& rm : h.rooms) {
        if (rm.production) continue;
        float in = rm.outdoor ? (rm.type == "pool" ? 0.f : 0.15f + r) : WT + r;
        markRect(rm.level, rm.x0 + in, rm.z0 + in, rm.x1 - in, rm.z1 - in, rm.type == "pool" ? 2 : 1);
    }
    // Pool edges: keep pool cells as water (2) and make the coping ring walkable (1).
    // Exterior approach in front of the main door.
    markRect(0, 13.0f, -5.5f, 17.0f, -0.4f, 1);
    // Doors
    for (auto& d : h.doors) {
        if (d.locked) continue;
        float half = std::max(0.05f, d.width / 2 - r * 0.6f);
        float depth = WT + r + 0.3f;
        if (d.vertical) markRect(d.level, d.x - depth, d.z - half, d.x + depth, d.z + half, 1);
        else markRect(d.level, d.x - half, d.z - depth, d.x + half, d.z + depth, 1);
    }
    // Furniture
    for (auto& f : h.furniture) {
        if (!f.blocksNav) continue;
        const Room* rm = h.room(f.room);
        int lvl = rm ? rm->level : 0;
        Quat q = Quat::axisAngle({0, 1, 0}, f.yaw);
        Vec3 ex = q.rotate({f.size.x / 2, 0, 0}), ez = q.rotate({0, 0, f.size.z / 2});
        float hx = std::fabs(ex.x) + std::fabs(ez.x) + r * 0.7f, hz = std::fabs(ex.z) + std::fabs(ez.z) + r * 0.7f;
        markRect(lvl, f.pos.x - hx, f.pos.z - hz, f.pos.x + hx, f.pos.z + hz, 0);
    }
    // Stairs: block under-stair area on lower level and stairwell hole above; create link.
    stairs_.clear();
    for (auto& st : h.stairs) {
        const Room* low = h.room(st.from); const Room* high = h.room(st.to);
        if (!low || !high) continue;
        Vec2 d = st.end - st.start;
        bool alongZ = std::fabs(d.y) > std::fabs(d.x);
        float x0 = alongZ ? st.start.x - st.width / 2 : std::min(st.start.x, st.end.x);
        float x1 = alongZ ? st.start.x + st.width / 2 : std::max(st.start.x, st.end.x);
        float z0 = alongZ ? std::min(st.start.y, st.end.y) : st.start.y - st.width / 2;
        float z1 = alongZ ? std::max(st.start.y, st.end.y) : st.start.y + st.width / 2;
        markRect(low->level, x0 - r, z0, x1 + r, z1 + r, 0);
        markRect(high->level, x0 - r, z0 - r, x1 + r, z1, 0);
        Vec2 dirn = d * (1.f / d.length());
        Vec2 lowP = st.start - dirn * 0.45f, highP = st.end + dirn * 0.45f;
        markRect(low->level, lowP.x - 0.3f, lowP.y - 0.3f, lowP.x + 0.3f, lowP.y + 0.3f, 1);
        markRect(high->level, highP.x - 0.3f, highP.y - 0.3f, highP.x + 0.3f, highP.y + 0.3f, 1);
        StairLink L;
        int lcx = int((lowP.x - ox_) / CELL), lcz = int((lowP.y - oz_) / CELL);
        int hcx = int((highP.x - ox_) / CELL), hcz = int((highP.y - oz_) / CELL);
        L.lowCell = low->level * w_ * d_ + idx(lcx, lcz);
        L.highCell = high->level * w_ * d_ + idx(hcx, hcz);
        L.low = {lowP.x, h.levelY(low->level), lowP.y};
        L.high = {highP.x, h.levelY(high->level), highP.y};
        L.a = st.start; L.b = st.end; L.width = st.width;
        stairs_.push_back(L);
    }
    labelComponents();
}

bool NavGrid::walkable(int level, int cx, int cz) const {
    if (level < 0 || level >= (int)cells_.size() || cx < 0 || cz < 0 || cx >= w_ || cz >= d_) return false;
    return cells_[level][idx(cx, cz)] != 0;
}
bool NavGrid::walkableAt(int level, float x, float z) const { return walkable(level, int((x - ox_) / CELL), int((z - oz_) / CELL)); }
int NavGrid::walkableCount(int level) const { int n = 0; for (auto c : cells_[level]) n += c != 0; return n; }

bool NavGrid::stairHeight(float x, float z, float& y) const {
    for (auto& s : stairs_) {
        Vec2 d = s.b - s.a; float len2 = d.dot(d);
        float t = (Vec2(x, z) - s.a).dot(d) / len2;
        Vec2 closest = s.a + d * clampf(t, 0, 1);
        if (t < -0.05f || t > 1.05f || (Vec2(x, z) - closest).length() > s.width / 2 + 0.2f) continue;
        y = lerpf(s.low.y, s.high.y, clampf(t, 0, 1));
        return true;
    }
    return false;
}

bool NavGrid::lineOfSight(int level, float x0, float z0, float x1, float z1) const {
    float dx = x1 - x0, dz = z1 - z0;
    float len = std::sqrt(dx * dx + dz * dz);
    int steps = std::max(1, int(len / (CELL * 0.5f)));
    for (int i = 0; i <= steps; i++) {
        float t = float(i) / steps;
        if (!walkableAt(level, x0 + dx * t, z0 + dz * t)) return false;
    }
    return true;
}

Vec3 NavGrid::nearestWalkable(const Vec3& p) const {
    int level = 0;
    for (int l = 0; l < (int)levelY_.size(); l++) if (p.y >= levelY_[l] - 0.6f) level = l;
    int cx = int((p.x - ox_) / CELL), cz = int((p.z - oz_) / CELL);
    if (walkable(level, cx, cz)) return p;
    for (int r = 1; r < 40; r++)
        for (int dz = -r; dz <= r; dz++)
            for (int dx = -r; dx <= r; dx++) {
                if (std::abs(dx) != r && std::abs(dz) != r) continue;
                if (walkable(level, cx + dx, cz + dz)) return {ox_ + (cx + dx + 0.5f) * CELL, levelY_[level], oz_ + (cz + dz + 0.5f) * CELL};
            }
    return p;
}

std::vector<Vec3> NavGrid::findPath(const Vec3& from, const Vec3& to, int maxExpand) const {
    std::vector<Vec3> out;
    if (cells_.empty()) return out;
    Vec3 a = nearestWalkable(from), b = nearestWalkable(to);
    auto levelOf = [&](float y) { int l = 0; for (int i = 0; i < (int)levelY_.size(); i++) if (y >= levelY_[i] - 0.6f) l = i; return l; };
    int la = levelOf(a.y), lb = levelOf(b.y);
    int plane = w_ * d_;
    auto cellOf = [&](const Vec3& p, int l) { return l * plane + idx(clampf(int((p.x - ox_) / CELL), 0, w_ - 1), clampf(int((p.z - oz_) / CELL), 0, d_ - 1)); };
    int start = cellOf(a, la), goal = cellOf(b, lb);
    if (start == goal) { out.push_back(b); return out; }
    auto pos = [&](int c) { int l = c / plane, r = c % plane; return Vec3(ox_ + (r % w_ + 0.5f) * CELL, levelY_[l], oz_ + (r / w_ + 0.5f) * CELL); };
    auto heur = [&](int c) {
        Vec3 p = pos(c), g = pos(goal);
        float hdist = distXZ(p, g);
        if (c / plane != goal / plane && !stairs_.empty()) {
            const auto& s = stairs_[0];
            hdist = distXZ(p, s.low) + distXZ(s.high, g);
        }
        return hdist;
    };
    if (!comp_.empty() && (comp_[start] < 0 || comp_[start] != comp_[goal])) return out;   // unreachable: answer instantly
    size_t total = cells_.size() * size_t(plane);
    if (g_.size() != total) { g_.assign(total, 0); parent_.assign(total, -1); stamp_.assign(total, 0); gen_ = 0; }
    if (++gen_ == 0) { std::fill(stamp_.begin(), stamp_.end(), 0); gen_ = 1; }
    auto gGet = [&](int c) { return stamp_[c] == gen_ ? g_[c] : 1e30f; };
    using QE = std::pair<float, int>;
    std::priority_queue<QE, std::vector<QE>, std::greater<QE>> open;
    stamp_[start] = gen_; g_[start] = 0; parent_[start] = -1;
    open.push({heur(start), start});
    int expanded = 0; bool found = false;
    while (!open.empty() && expanded < maxExpand) {
        auto [f, c] = open.top(); open.pop();
        if (c == goal) { found = true; break; }
        float gc = g_[c];
        if (f - heur(c) > gc + 1e-3f) continue;
        expanded++;
        int l = c / plane, r = c % plane, cx = r % w_, cz = r / w_;
        uint8_t here = cells_[l][r];
        auto relax = [&](int n, float cost) {
            float ng = gc + cost;
            if (ng < gGet(n)) { stamp_[n] = gen_; g_[n] = ng; parent_[n] = c; open.push({ng + heur(n), n}); }
        };
        for (int dz = -1; dz <= 1; dz++)
            for (int dx = -1; dx <= 1; dx++) {
                if (!dx && !dz) continue;
                int nx = cx + dx, nz = cz + dz;
                if (!walkable(l, nx, nz)) continue;
                if (dx && dz && (!walkable(l, cx + dx, cz) || !walkable(l, cx, cz + dz))) continue;
                uint8_t nv = cells_[l][idx(nx, nz)];
                float cost = (dx && dz) ? 1.4142f * CELL : CELL;
                if (nv == 2 && here != 2) cost += 4.f; // entering water is discouraged unless needed
                relax(l * plane + idx(nx, nz), cost);
            }
        for (auto& s : stairs_) {
            if (c == s.lowCell) relax(s.highCell, (s.b - s.a).length() * 1.3f);
            if (c == s.highCell) relax(s.lowCell, (s.b - s.a).length() * 1.3f);
        }
    }
    if (!found) return out;
    std::vector<int> cellsPath;
    for (int c = goal; c != start && c >= 0; c = parent_[c]) cellsPath.push_back(c);
    cellsPath.push_back(start);
    std::reverse(cellsPath.begin(), cellsPath.end());
    // Convert to waypoints with string pulling on each level; stair transitions kept explicitly.
    std::vector<Vec3> raw;
    for (int c : cellsPath) raw.push_back(pos(c));
    raw.back() = b;
    size_t i = 0;
    out.push_back(raw[0]);
    while (i < raw.size() - 1) {
        size_t best = i + 1;
        int li = levelOf(raw[i].y);
        for (size_t j = i + 1; j < raw.size(); j++) {
            if (levelOf(raw[j].y) != li) { best = j; break; }
            if (lineOfSight(li, raw[i].x, raw[i].z, raw[j].x, raw[j].z)) best = j;
            else if (j > i + 24) break;
        }
        if (levelOf(raw[best].y) != li) {
            // stair traversal: add stair bottom/top points for smooth climb
            out.push_back(raw[best - 1]);
            out.push_back(raw[best]);
        } else out.push_back(raw[best]);
        i = best;
    }
    return out;
}

// ------------------------------------------------------------------ Validation
Json HouseValidation::toJson() const {
    Json j = Json::object();
    j["ok"] = ok;
    Json e = Json::array(); for (auto& s : errors) e.push(s); j["errors"] = e;
    Json w = Json::array(); for (auto& s : warnings) w.push(s); j["warnings"] = w;
    return j;
}

HouseValidation validateHouse(const HouseDef& def, const NavGrid& nav) {
    HouseValidation v;
    auto err = [&](const std::string& s) { v.ok = false; v.errors.push_back(s); };
    static const char* required[] = {"living", "kitchen", "diary", "hoh", "bedroom", "yard", "arena"};
    for (auto r : required) if (!def.roomOfType(r)) err(std::string("missing required room type: ") + r);
    // Overlap check for indoor rooms on the same level.
    for (size_t i = 0; i < def.rooms.size(); i++)
        for (size_t j = i + 1; j < def.rooms.size(); j++) {
            auto& a = def.rooms[i]; auto& b = def.rooms[j];
            if (a.level != b.level || a.outdoor || b.outdoor) continue;
            float ox = std::min(a.x1, b.x1) - std::max(a.x0, b.x0), oz = std::min(a.z1, b.z1) - std::max(a.z0, b.z0);
            if (ox > 0.05f && oz > 0.05f) err("rooms overlap: " + a.id + " / " + b.id);
        }
    // Every door must reference known rooms.
    for (auto& d : def.doors) {
        if (!def.room(d.a)) err("door references unknown room " + d.a);
        if (d.b != "outside" && !def.room(d.b)) err("door references unknown room " + d.b);
    }
    // Reachability: from living room centre every accessible room must have a path.
    const Room* living = def.roomOfType("living");
    if (living) {
        Vec3 start = living->center(def.levelY(living->level));
        for (auto& r : def.rooms) {
            if (r.production || r.hidden || r.type == "jury" || r.type == "pool") continue;
            Vec3 c = r.center(def.levelY(r.level));
            auto p = nav.findPath(start, c);
            if (p.empty()) err("room not reachable from living room: " + r.id);
        }
    }
    // Furniture inside its room
    for (auto& f : def.furniture) {
        const Room* r = def.room(f.room);
        if (!r) { err("furniture " + f.id + " in unknown room"); continue; }
        if (!r->contains(f.pos.x, f.pos.z)) v.warnings.push_back("furniture " + f.id + " outside room bounds");
    }
    // Camera coverage
    std::set<std::string> covered;
    for (auto& c : def.cameras) covered.insert(c.room);
    for (auto& r : def.rooms) {
        if (r.production || r.type == "bathroom" || r.type == "hallway" || r.type == "foyer" || r.type == "pantry" || r.type == "storage" || r.type == "stairs" || r.type == "balcony") continue;
        if (!covered.count(r.id)) v.warnings.push_back("no camera covers room " + r.id);
    }
    int beds = 0;
    for (auto& f : def.furniture) if ((f.type == "bed" || f.type == "cot" || f.type == "hoh_bed") && def.room(f.room) && def.room(f.room)->type != "jury") beds += (int)f.seats.size();
    if (beds < 16) v.warnings.push_back("only " + std::to_string(beds) + " sleeping places for a 16-houseguest cast");
    return v;
}

} // namespace zmf

namespace zmf {
void NavGrid::labelComponents() {
    int plane = w_ * d_;
    comp_.assign(cells_.size() * size_t(plane), -1);
    int next = 0;
    std::vector<int> stack;
    for (int l = 0; l < (int)cells_.size(); l++)
        for (int r = 0; r < plane; r++) {
            int c0 = l * plane + r;
            if (!cells_[l][r] || comp_[c0] >= 0) continue;
            comp_[c0] = next; stack.push_back(c0);
            while (!stack.empty()) {
                int c = stack.back(); stack.pop_back();
                int ll = c / plane, rr = c % plane, cx = rr % w_, cz = rr / w_;
                for (int k = 0; k < 4; k++) {
                    int nx = cx + (k == 0) - (k == 1), nz = cz + (k == 2) - (k == 3);
                    if (!walkable(ll, nx, nz)) continue;
                    int n = ll * plane + idx(nx, nz);
                    if (comp_[n] < 0) { comp_[n] = next; stack.push_back(n); }
                }
                for (auto& s : stairs_) {
                    int n = c == s.lowCell ? s.highCell : c == s.highCell ? s.lowCell : -1;
                    if (n >= 0 && comp_[n] < 0) { comp_[n] = next; stack.push_back(n); }
                }
            }
            next++;
        }
}
int NavGrid::componentAt(const Vec3& p) const {
    if (comp_.empty()) return -1;
    Vec3 a = nearestWalkable(p);
    int l = 0; for (int i = 0; i < (int)levelY_.size(); i++) if (a.y >= levelY_[i] - 0.6f) l = i;
    int cx = std::max(0, std::min(w_ - 1, int((a.x - ox_) / CELL))), cz = std::max(0, std::min(d_ - 1, int((a.z - oz_) / CELL)));
    return comp_[l * w_ * d_ + idx(cx, cz)];
}
} // namespace zmf
