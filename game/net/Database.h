// WorldFamilyTree RTV - permanent network database (SQLite, WAL journal).
// Genealogy and voice data live in their own tables, separate from footage.
#pragma once
#include "core/Json.h"
#include <mutex>
#include <string>
#include <vector>

struct sqlite3;

namespace zmf {

struct DeviceRecord { std::string id, name, tokenHash; int64_t paired = 0, lastSeen = 0; bool revoked = false; };

class Database {
public:
    ~Database();
    bool open(const std::string& path, std::string& err);
    void close();
    bool isOpen() const { return db_ != nullptr; }
    static const char* schemaSql();

    // Settings / blobs
    bool setValue(const std::string& key, const std::string& value);
    std::string value(const std::string& key, const std::string& def = "") const;

    // Seasons & checkpoints (crash recovery)
    int createSeason(const std::string& title, const Json& config, const Json& house, const Json& cast);
    bool finishSeason(int season, const Json& results);
    bool saveCheckpoint(int season, double simTime, const std::string& state, int keep = 12);
    bool latestCheckpoint(int& season, double& simTime, std::string& state) const;
    Json seasons() const;
    Json seasonRow(int id) const;

    // Contestants (permanent careers)
    bool upsertContestant(const std::string& id, const Json& data);
    Json contestants() const;

    // Genealogy & VoiceDNA (separate tables)
    bool saveFamilyTree(const Json& tree);
    Json familyTree() const;
    bool saveVoiceDNA(const Json& v);
    Json voiceDNA() const;

    // Episodes
    bool upsertEpisode(const std::string& id, int season, const Json& data);
    Json episodes(int season = -1) const;

    // Devices & fan votes
    bool addDevice(const DeviceRecord& d);
    bool touchDevice(const std::string& tokenHash, DeviceRecord* out);
    bool revokeDevice(const std::string& id);
    std::vector<DeviceRecord> devices() const;
    bool castFanVote(int season, const std::string& deviceId, int houseguest);   // one vote per device per season (re-vote replaces)
    std::vector<std::pair<int, int>> fanVotes(int season) const;

    // Event log (season archive)
    bool appendEvents(int season, const std::vector<Json>& events);

private:
    bool exec(const std::string& sql) const;
    sqlite3* db_ = nullptr;
    mutable std::recursive_mutex m_;
};

std::string sha256Hex(const std::string& data);
std::string randomToken(int bytes = 24);

} // namespace zmf
