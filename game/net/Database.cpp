#include "Database.h"
#include "core/Log.h"
#include "platform/Platform.h"
#include "sqlite3.h"
#include <cstring>
#include <random>

namespace zmf {

const char* Database::schemaSql() {
    return R"SQL(
CREATE TABLE IF NOT EXISTS settings (key TEXT PRIMARY KEY, value TEXT NOT NULL);
CREATE TABLE IF NOT EXISTS seasons (id INTEGER PRIMARY KEY AUTOINCREMENT, title TEXT NOT NULL, created INTEGER NOT NULL,
    finished INTEGER, config TEXT, house TEXT, cast TEXT, results TEXT);
CREATE TABLE IF NOT EXISTS checkpoints (id INTEGER PRIMARY KEY AUTOINCREMENT, season INTEGER NOT NULL, sim_time REAL NOT NULL,
    created INTEGER NOT NULL, state TEXT NOT NULL);
CREATE INDEX IF NOT EXISTS checkpoints_season ON checkpoints(season, id);
CREATE TABLE IF NOT EXISTS contestants (id TEXT PRIMARY KEY, data TEXT NOT NULL, updated INTEGER NOT NULL);
CREATE TABLE IF NOT EXISTS genealogy (id INTEGER PRIMARY KEY CHECK (id = 1), tree TEXT NOT NULL, updated INTEGER NOT NULL);
CREATE TABLE IF NOT EXISTS voicedna (id INTEGER PRIMARY KEY CHECK (id = 1), data TEXT NOT NULL, updated INTEGER NOT NULL);
CREATE TABLE IF NOT EXISTS episodes (id TEXT PRIMARY KEY, season INTEGER NOT NULL, data TEXT NOT NULL, updated INTEGER NOT NULL);
CREATE TABLE IF NOT EXISTS devices (id TEXT PRIMARY KEY, name TEXT, token_hash TEXT UNIQUE NOT NULL, paired INTEGER, last_seen INTEGER, revoked INTEGER DEFAULT 0);
CREATE TABLE IF NOT EXISTS fan_votes (season INTEGER NOT NULL, device TEXT NOT NULL, houseguest INTEGER NOT NULL, cast_at INTEGER NOT NULL,
    PRIMARY KEY (season, device));
CREATE TABLE IF NOT EXISTS events (season INTEGER NOT NULL, event_id INTEGER NOT NULL, data TEXT NOT NULL, PRIMARY KEY (season, event_id));
)SQL";
}

Database::~Database() { close(); }

bool Database::open(const std::string& path, std::string& err) {
    std::lock_guard<std::recursive_mutex> lk(m_);
    if (sqlite3_open(path.c_str(), &db_) != SQLITE_OK) { err = db_ ? sqlite3_errmsg(db_) : "sqlite open failed"; close(); return false; }
    sqlite3_busy_timeout(db_, 3000);
    exec("PRAGMA journal_mode=WAL;");
    exec("PRAGMA synchronous=NORMAL;");
    if (!exec(schemaSql())) { err = sqlite3_errmsg(db_); return false; }
    setValue("schema_version", "1");
    return true;
}

void Database::close() {
    std::lock_guard<std::recursive_mutex> lk(m_);
    if (db_) { sqlite3_close(db_); db_ = nullptr; }
}

bool Database::exec(const std::string& sql) const {
    char* e = nullptr;
    if (sqlite3_exec(db_, sql.c_str(), nullptr, nullptr, &e) != SQLITE_OK) { ZLOG_E("SQL error: %s", e ? e : "?"); sqlite3_free(e); return false; }
    return true;
}

namespace {
struct Stmt {
    sqlite3_stmt* s = nullptr;
    Stmt(sqlite3* db, const char* sql) { if (sqlite3_prepare_v2(db, sql, -1, &s, nullptr) != SQLITE_OK) { ZLOG_E("SQL prepare: %s", sqlite3_errmsg(db)); s = nullptr; } }
    ~Stmt() { if (s) sqlite3_finalize(s); }
    Stmt& t(int i, const std::string& v) { sqlite3_bind_text(s, i, v.c_str(), (int)v.size(), SQLITE_TRANSIENT); return *this; }
    Stmt& n(int i, int64_t v) { sqlite3_bind_int64(s, i, v); return *this; }
    Stmt& d(int i, double v) { sqlite3_bind_double(s, i, v); return *this; }
    bool step() { return s && sqlite3_step(s) == SQLITE_ROW; }
    bool run() { return s && sqlite3_step(s) == SQLITE_DONE; }
    std::string col(int i) { const unsigned char* p = sqlite3_column_text(s, i); return p ? (const char*)p : ""; }
    int64_t coln(int i) { return sqlite3_column_int64(s, i); }
    double cold(int i) { return sqlite3_column_double(s, i); }
};
}

bool Database::setValue(const std::string& k, const std::string& v) {
    std::lock_guard<std::recursive_mutex> lk(m_);
    return Stmt(db_, "INSERT INTO settings(key,value) VALUES(?,?) ON CONFLICT(key) DO UPDATE SET value=excluded.value").t(1, k).t(2, v).run();
}
std::string Database::value(const std::string& k, const std::string& def) const {
    std::lock_guard<std::recursive_mutex> lk(m_);
    Stmt s(db_, "SELECT value FROM settings WHERE key=?"); s.t(1, k);
    return s.step() ? s.col(0) : def;
}

int Database::createSeason(const std::string& title, const Json& config, const Json& house, const Json& cast) {
    std::lock_guard<std::recursive_mutex> lk(m_);
    Stmt s(db_, "INSERT INTO seasons(title,created,config,house,cast) VALUES(?,?,?,?,?)");
    s.t(1, title).n(2, unixTime()).t(3, config.dump()).t(4, house.dump()).t(5, cast.dump());
    if (!s.run()) return -1;
    return (int)sqlite3_last_insert_rowid(db_);
}
bool Database::finishSeason(int season, const Json& results) {
    std::lock_guard<std::recursive_mutex> lk(m_);
    return Stmt(db_, "UPDATE seasons SET finished=?, results=? WHERE id=?").n(1, unixTime()).t(2, results.dump()).n(3, season).run();
}
bool Database::saveCheckpoint(int season, double simTime, const std::string& state, int keep) {
    std::lock_guard<std::recursive_mutex> lk(m_);
    exec("BEGIN");
    bool ok = Stmt(db_, "INSERT INTO checkpoints(season,sim_time,created,state) VALUES(?,?,?,?)").n(1, season).d(2, simTime).n(3, unixTime()).t(4, state).run();
    Stmt(db_, "DELETE FROM checkpoints WHERE season=? AND id NOT IN (SELECT id FROM checkpoints WHERE season=? ORDER BY id DESC LIMIT ?)").n(1, season).n(2, season).n(3, keep).run();
    exec(ok ? "COMMIT" : "ROLLBACK");
    return ok;
}
bool Database::latestCheckpoint(int& season, double& simTime, std::string& state) const {
    std::lock_guard<std::recursive_mutex> lk(m_);
    Stmt s(db_, "SELECT season, sim_time, state FROM checkpoints ORDER BY id DESC LIMIT 1");
    if (!s.step()) return false;
    season = (int)s.coln(0); simTime = s.cold(1); state = s.col(2);
    return true;
}
Json Database::seasons() const {
    std::lock_guard<std::recursive_mutex> lk(m_);
    Json a = Json::array();
    Stmt s(db_, "SELECT id,title,created,finished,results FROM seasons ORDER BY id");
    while (s.step()) { Json o = Json::object(); o["id"] = (int)s.coln(0); o["title"] = s.col(1); o["created"] = (double)s.coln(2); o["finished"] = (double)s.coln(3); o["results"] = Json::parse(s.col(4)); a.push(o); }
    return a;
}
Json Database::seasonRow(int id) const {
    std::lock_guard<std::recursive_mutex> lk(m_);
    Stmt s(db_, "SELECT title,config,house,cast,results FROM seasons WHERE id=?"); s.n(1, id);
    Json o = Json::object();
    if (s.step()) { o["title"] = s.col(0); o["config"] = Json::parse(s.col(1)); o["house"] = Json::parse(s.col(2)); o["cast"] = Json::parse(s.col(3)); o["results"] = Json::parse(s.col(4)); }
    return o;
}
bool Database::upsertContestant(const std::string& id, const Json& data) {
    std::lock_guard<std::recursive_mutex> lk(m_);
    return Stmt(db_, "INSERT INTO contestants(id,data,updated) VALUES(?,?,?) ON CONFLICT(id) DO UPDATE SET data=excluded.data, updated=excluded.updated").t(1, id).t(2, data.dump()).n(3, unixTime()).run();
}
Json Database::contestants() const {
    std::lock_guard<std::recursive_mutex> lk(m_);
    Json a = Json::array();
    Stmt s(db_, "SELECT data FROM contestants ORDER BY id");
    while (s.step()) a.push(Json::parse(s.col(0)));
    return a;
}
bool Database::saveFamilyTree(const Json& t) {
    std::lock_guard<std::recursive_mutex> lk(m_);
    return Stmt(db_, "INSERT INTO genealogy(id,tree,updated) VALUES(1,?,?) ON CONFLICT(id) DO UPDATE SET tree=excluded.tree, updated=excluded.updated").t(1, t.dump()).n(2, unixTime()).run();
}
Json Database::familyTree() const {
    std::lock_guard<std::recursive_mutex> lk(m_);
    Stmt s(db_, "SELECT tree FROM genealogy WHERE id=1");
    return s.step() ? Json::parse(s.col(0)) : Json();
}
bool Database::saveVoiceDNA(const Json& v) {
    std::lock_guard<std::recursive_mutex> lk(m_);
    return Stmt(db_, "INSERT INTO voicedna(id,data,updated) VALUES(1,?,?) ON CONFLICT(id) DO UPDATE SET data=excluded.data, updated=excluded.updated").t(1, v.dump()).n(2, unixTime()).run();
}
Json Database::voiceDNA() const {
    std::lock_guard<std::recursive_mutex> lk(m_);
    Stmt s(db_, "SELECT data FROM voicedna WHERE id=1");
    return s.step() ? Json::parse(s.col(0)) : Json();
}
bool Database::upsertEpisode(const std::string& id, int season, const Json& data) {
    std::lock_guard<std::recursive_mutex> lk(m_);
    return Stmt(db_, "INSERT INTO episodes(id,season,data,updated) VALUES(?,?,?,?) ON CONFLICT(id) DO UPDATE SET data=excluded.data, updated=excluded.updated")
        .t(1, id).n(2, season).t(3, data.dump()).n(4, unixTime()).run();
}
Json Database::episodes(int season) const {
    std::lock_guard<std::recursive_mutex> lk(m_);
    Json a = Json::array();
    Stmt s(db_, season < 0 ? "SELECT data FROM episodes ORDER BY season, id" : "SELECT data FROM episodes WHERE season=? ORDER BY id");
    if (season >= 0) s.n(1, season);
    while (s.step()) a.push(Json::parse(s.col(0)));
    return a;
}
bool Database::addDevice(const DeviceRecord& d) {
    std::lock_guard<std::recursive_mutex> lk(m_);
    return Stmt(db_, "INSERT INTO devices(id,name,token_hash,paired,last_seen,revoked) VALUES(?,?,?,?,?,0)").t(1, d.id).t(2, d.name).t(3, d.tokenHash).n(4, d.paired).n(5, d.lastSeen).run();
}
bool Database::touchDevice(const std::string& h, DeviceRecord* out) {
    std::lock_guard<std::recursive_mutex> lk(m_);
    Stmt s(db_, "SELECT id,name,paired,revoked FROM devices WHERE token_hash=?"); s.t(1, h);
    if (!s.step() || s.coln(3)) return false;
    if (out) { out->id = s.col(0); out->name = s.col(1); out->paired = s.coln(2); out->tokenHash = h; }
    std::string id = s.col(0);
    Stmt(db_, "UPDATE devices SET last_seen=? WHERE id=?").n(1, unixTime()).t(2, id).run();
    return true;
}
bool Database::revokeDevice(const std::string& id) {
    std::lock_guard<std::recursive_mutex> lk(m_);
    return Stmt(db_, "UPDATE devices SET revoked=1 WHERE id=?").t(1, id).run();
}
std::vector<DeviceRecord> Database::devices() const {
    std::lock_guard<std::recursive_mutex> lk(m_);
    std::vector<DeviceRecord> v;
    Stmt s(db_, "SELECT id,name,paired,last_seen,revoked FROM devices ORDER BY paired");
    while (s.step()) { DeviceRecord d; d.id = s.col(0); d.name = s.col(1); d.paired = s.coln(2); d.lastSeen = s.coln(3); d.revoked = s.coln(4) != 0; v.push_back(d); }
    return v;
}
bool Database::castFanVote(int season, const std::string& dev, int hg) {
    std::lock_guard<std::recursive_mutex> lk(m_);
    return Stmt(db_, "INSERT INTO fan_votes(season,device,houseguest,cast_at) VALUES(?,?,?,?) ON CONFLICT(season,device) DO UPDATE SET houseguest=excluded.houseguest, cast_at=excluded.cast_at")
        .n(1, season).t(2, dev).n(3, hg).n(4, unixTime()).run();
}
std::vector<std::pair<int, int>> Database::fanVotes(int season) const {
    std::lock_guard<std::recursive_mutex> lk(m_);
    std::vector<std::pair<int, int>> v;
    Stmt s(db_, "SELECT houseguest, COUNT(*) FROM fan_votes WHERE season=? GROUP BY houseguest"); s.n(1, season);
    while (s.step()) v.push_back({(int)s.coln(0), (int)s.coln(1)});
    return v;
}
bool Database::appendEvents(int season, const std::vector<Json>& events) {
    std::lock_guard<std::recursive_mutex> lk(m_);
    exec("BEGIN");
    for (auto& e : events) Stmt(db_, "INSERT OR REPLACE INTO events(season,event_id,data) VALUES(?,?,?)").n(1, season).n(2, e.get("id").i()).t(3, e.dump()).run();
    return exec("COMMIT");
}

// ---------------------------------------------------------------- SHA-256 (FIPS 180-4) for token hashing
std::string sha256Hex(const std::string& data) {
    static const uint32_t K[64] = {
        0x428a2f98, 0x71374491, 0xb5c0fbcf, 0xe9b5dba5, 0x3956c25b, 0x59f111f1, 0x923f82a4, 0xab1c5ed5, 0xd807aa98, 0x12835b01, 0x243185be, 0x550c7dc3,
        0x72be5d74, 0x80deb1fe, 0x9bdc06a7, 0xc19bf174, 0xe49b69c1, 0xefbe4786, 0x0fc19dc6, 0x240ca1cc, 0x2de92c6f, 0x4a7484aa, 0x5cb0a9dc, 0x76f988da,
        0x983e5152, 0xa831c66d, 0xb00327c8, 0xbf597fc7, 0xc6e00bf3, 0xd5a79147, 0x06ca6351, 0x14292967, 0x27b70a85, 0x2e1b2138, 0x4d2c6dfc, 0x53380d13,
        0x650a7354, 0x766a0abb, 0x81c2c92e, 0x92722c85, 0xa2bfe8a1, 0xa81a664b, 0xc24b8b70, 0xc76c51a3, 0xd192e819, 0xd6990624, 0xf40e3585, 0x106aa070,
        0x19a4c116, 0x1e376c08, 0x2748774c, 0x34b0bcb5, 0x391c0cb3, 0x4ed8aa4a, 0x5b9cca4f, 0x682e6ff3, 0x748f82ee, 0x78a5636f, 0x84c87814, 0x8cc70208,
        0x90befffa, 0xa4506ceb, 0xbef9a3f7, 0xc67178f2};
    uint32_t h[8] = {0x6a09e667, 0xbb67ae85, 0x3c6ef372, 0xa54ff53a, 0x510e527f, 0x9b05688c, 0x1f83d9ab, 0x5be0cd19};
    std::string m = data;
    uint64_t bits = uint64_t(data.size()) * 8;
    m += char(0x80);
    while (m.size() % 64 != 56) m += char(0);
    for (int i = 7; i >= 0; i--) m += char((bits >> (i * 8)) & 0xff);
    auto rotr = [](uint32_t x, int n) { return (x >> n) | (x << (32 - n)); };
    for (size_t off = 0; off < m.size(); off += 64) {
        uint32_t w[64];
        for (int i = 0; i < 16; i++) w[i] = (uint32_t(uint8_t(m[off + i * 4])) << 24) | (uint32_t(uint8_t(m[off + i * 4 + 1])) << 16) | (uint32_t(uint8_t(m[off + i * 4 + 2])) << 8) | uint8_t(m[off + i * 4 + 3]);
        for (int i = 16; i < 64; i++) {
            uint32_t s0 = rotr(w[i - 15], 7) ^ rotr(w[i - 15], 18) ^ (w[i - 15] >> 3), s1 = rotr(w[i - 2], 17) ^ rotr(w[i - 2], 19) ^ (w[i - 2] >> 10);
            w[i] = w[i - 16] + s0 + w[i - 7] + s1;
        }
        uint32_t a = h[0], b = h[1], c = h[2], d = h[3], e = h[4], f = h[5], g = h[6], hh = h[7];
        for (int i = 0; i < 64; i++) {
            uint32_t S1 = rotr(e, 6) ^ rotr(e, 11) ^ rotr(e, 25), ch = (e & f) ^ (~e & g), t1 = hh + S1 + ch + K[i] + w[i];
            uint32_t S0 = rotr(a, 2) ^ rotr(a, 13) ^ rotr(a, 22), mj = (a & b) ^ (a & c) ^ (b & c), t2 = S0 + mj;
            hh = g; g = f; f = e; e = d + t1; d = c; c = b; b = a; a = t1 + t2;
        }
        h[0] += a; h[1] += b; h[2] += c; h[3] += d; h[4] += e; h[5] += f; h[6] += g; h[7] += hh;
    }
    std::string out;
    for (int i = 0; i < 8; i++) out += strf("%08x", h[i]);
    return out;
}

std::string randomToken(int bytes) {
    std::random_device rd;
    std::string s;
    static const char* hex = "0123456789abcdef";
    for (int i = 0; i < bytes; i++) { unsigned v = rd() & 0xff; s += hex[v >> 4]; s += hex[v & 15]; }
    return s;
}

} // namespace zmf
