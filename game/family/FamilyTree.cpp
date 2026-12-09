#include "FamilyTree.h"
#include "core/Log.h"
#include <sstream>
#include <queue>
#include <cctype>
#include <ctime>

namespace zmf {

const char* confidenceName(Confidence c) {
    switch (c) { case Confidence::Verified: return "verified"; case Confidence::Probable: return "probable"; case Confidence::Possible: return "possible"; default: return "unverified"; }
}
const char* branchName(Branch b) {
    switch (b) { case Branch::Documented: return "documented"; case Branch::Unverified: return "unverified"; default: return "fictional"; }
}
std::string FamilyTree::branchName(Branch b) const { return zmf::branchName(b); }

int parseYear(const std::string& d) {
    // GEDCOM dates: "12 MAR 1901", "ABT 1850", "BET 1800 AND 1810", "1901"
    int best = 0;
    for (size_t i = 0; i + 3 < d.size() + 1; i++) {
        if (i + 4 <= d.size() && isdigit((unsigned char)d[i]) && isdigit((unsigned char)d[i + 1]) && isdigit((unsigned char)d[i + 2]) && isdigit((unsigned char)d[i + 3]) &&
            (i + 4 == d.size() || !isdigit((unsigned char)d[i + 4])) && (i == 0 || !isdigit((unsigned char)d[i - 1]))) {
            best = std::stoi(d.substr(i, 4));
            break;
        }
    }
    return best;
}

bool Person::living(int year) const {
    if (deathYear || deceasedFlag || !deathDate.empty()) return false;
    if (birthYear == 0) return branch != Branch::Fictional;  // unknown: treat as possibly living (conservative)
    return year - birthYear < 105;
}

Json Person::toJson() const {
    Json j = Json::object();
    j["id"] = id; j["xref"] = xref; j["given"] = given; j["surname"] = surname; j["sex"] = sex;
    j["birthDate"] = birthDate; j["birthPlace"] = birthPlace; j["deathDate"] = deathDate; j["deathPlace"] = deathPlace;
    j["birthYear"] = birthYear; j["deathYear"] = deathYear; j["title"] = title; j["occupation"] = occupation; j["notes"] = notes;
    j["confidence"] = confidenceName(confidence); j["branch"] = zmf::branchName(branch);
    j["royal"] = royal; j["famous"] = famous; j["deceased"] = deceasedFlag;
    j["likenessConsent"] = likenessConsent; j["voiceConsent"] = voiceConsent; j["castApproved"] = castApproved;
    Json s = Json::array();
    for (auto& c : sources) { Json o; o["source"] = c.source; o["page"] = c.page; o["note"] = c.note; s.push(o); }
    j["sources"] = s;
    Json ph = Json::array(); for (auto& p : photos) ph.push(p); j["photos"] = ph;
    Json rc = Json::array(); for (auto& r : recordings) rc.push(r); j["recordings"] = rc;
    return j;
}

Person Person::fromJson(const Json& j) {
    Person p;
    p.id = j.get("id").str(); p.xref = j.get("xref").str(); p.given = j.get("given").str(); p.surname = j.get("surname").str();
    p.sex = j.get("sex").str(); p.birthDate = j.get("birthDate").str(); p.birthPlace = j.get("birthPlace").str();
    p.deathDate = j.get("deathDate").str(); p.deathPlace = j.get("deathPlace").str(); p.birthYear = j.get("birthYear").i();
    p.deathYear = j.get("deathYear").i(); p.title = j.get("title").str(); p.occupation = j.get("occupation").str(); p.notes = j.get("notes").str();
    std::string c = j.get("confidence").str();
    p.confidence = c == "verified" ? Confidence::Verified : c == "probable" ? Confidence::Probable : c == "possible" ? Confidence::Possible : Confidence::Unverified;
    std::string b = j.get("branch").str();
    p.branch = b == "documented" ? Branch::Documented : b == "fictional" ? Branch::Fictional : Branch::Unverified;
    p.royal = j.get("royal").boolean(); p.famous = j.get("famous").boolean(); p.deceasedFlag = j.get("deceased").boolean();
    p.likenessConsent = j.get("likenessConsent").boolean(); p.voiceConsent = j.get("voiceConsent").boolean(); p.castApproved = j.get("castApproved").boolean();
    for (auto& s : j.get("sources").items()) p.sources.push_back({s.get("source").str(), s.get("page").str(), s.get("note").str()});
    for (auto& s : j.get("photos").items()) p.photos.push_back(s.str());
    for (auto& s : j.get("recordings").items()) p.recordings.push_back(s.str());
    return p;
}

std::string FamilyTree::addPerson(Person p) {
    if (p.id.empty()) { char b[32]; snprintf(b, sizeof b, "WFT-%06d", nextId_++); p.id = b; }
    else {
        int n = 0; if (sscanf(p.id.c_str(), "WFT-%d", &n) == 1) nextId_ = std::max(nextId_, n + 1);
    }
    std::string id = p.id;
    people_[id] = std::move(p);
    return id;
}

std::string FamilyTree::addFamily(const std::string& h, const std::string& w, const std::vector<ChildLink>& kids) {
    Family f; char b[32]; snprintf(b, sizeof b, "FAM-%06d", nextFam_++); f.id = b;
    f.husband = h; f.wife = w; f.children = kids;
    families_[f.id] = f;
    rebuildIndex();
    return f.id;
}

Person* FamilyTree::person(const std::string& id) { auto it = people_.find(id); return it == people_.end() ? nullptr : &it->second; }
const Person* FamilyTree::person(const std::string& id) const { auto it = people_.find(id); return it == people_.end() ? nullptr : &it->second; }

void FamilyTree::rebuildIndex() {
    famsOf_.clear(); famcOf_.clear();
    for (auto& kv : families_) {
        if (!kv.second.husband.empty()) famsOf_.insert({kv.second.husband, kv.first});
        if (!kv.second.wife.empty()) famsOf_.insert({kv.second.wife, kv.first});
        for (auto& c : kv.second.children) famcOf_.insert({c.person, kv.first});
    }
}

namespace {
struct GLine { int level; std::string xref, tag, value; };
std::vector<GLine> parseLines(const std::string& text) {
    std::vector<GLine> out;
    std::istringstream ss(text);
    std::string line;
    while (std::getline(ss, line)) {
        if (!line.empty() && line.back() == '\r') line.pop_back();
        if (line.size() >= 3 && (unsigned char)line[0] == 0xEF) line = line.substr(3); // BOM
        size_t p = 0;
        while (p < line.size() && isspace((unsigned char)line[p])) p++;
        if (p >= line.size() || !isdigit((unsigned char)line[p])) continue;
        GLine g;
        size_t e = line.find(' ', p);
        if (e == std::string::npos) continue;
        g.level = std::stoi(line.substr(p, e - p));
        p = e + 1;
        if (p < line.size() && line[p] == '@') {
            size_t e2 = line.find('@', p + 1);
            if (e2 == std::string::npos) continue;
            g.xref = line.substr(p, e2 - p + 1);
            p = e2 + 2;
        }
        e = line.find(' ', p);
        g.tag = line.substr(p, e == std::string::npos ? std::string::npos : e - p);
        if (e != std::string::npos) g.value = line.substr(e + 1);
        out.push_back(g);
    }
    return out;
}
}

bool FamilyTree::importGedcom(const std::string& text, std::string& report) {
    auto lines = parseLines(text);
    if (lines.empty() || lines[0].tag != "HEAD") { report = "Not a GEDCOM file (missing HEAD record)"; return false; }
    std::map<std::string, std::string> xrefToId;
    std::map<std::string, std::string> sourceTitles;
    int nIndi = 0, nFam = 0;
    // Pass 1: sources
    for (size_t i = 0; i < lines.size(); i++) {
        if (lines[i].level == 0 && lines[i].tag == "SOUR" && !lines[i].xref.empty()) {
            for (size_t k = i + 1; k < lines.size() && lines[k].level > 0; k++)
                if (lines[k].level == 1 && lines[k].tag == "TITL") sourceTitles[lines[i].xref] = lines[k].value;
        }
    }
    // Pass 2: individuals
    for (size_t i = 0; i < lines.size(); i++) {
        if (lines[i].level != 0 || lines[i].tag != "INDI") continue;
        Person p; p.xref = lines[i].xref;
        std::string ctx1, ctx2;
        for (size_t k = i + 1; k < lines.size() && lines[k].level > 0; k++) {
            const GLine& g = lines[k];
            if (g.level == 1) {
                ctx1 = g.tag;
                if (g.tag == "NAME" && p.given.empty() && p.surname.empty()) {
                    size_t a = g.value.find('/'), b = g.value.rfind('/');
                    if (a != std::string::npos && b > a) { p.surname = g.value.substr(a + 1, b - a - 1); p.given = g.value.substr(0, a); }
                    else p.given = g.value;
                    while (!p.given.empty() && p.given.back() == ' ') p.given.pop_back();
                } else if (g.tag == "SEX") p.sex = g.value.substr(0, 1);
                else if (g.tag == "DEAT") { p.deceasedFlag = true; }
                else if (g.tag == "TITL") { p.title = g.value; }
                else if (g.tag == "OCCU") p.occupation = g.value;
                else if (g.tag == "NOTE") p.notes += (p.notes.empty() ? "" : " ") + g.value;
                else if (g.tag == "SOUR") p.sources.push_back({sourceTitles.count(g.value) ? sourceTitles[g.value] : g.value, "", ""});
                else if (g.tag == "_ZMF_BRANCH") p.branch = g.value == "fictional" ? Branch::Fictional : g.value == "unverified" ? Branch::Unverified : Branch::Documented;
                else if (g.tag == "_ZMF_CONF") {
                    p.confidence = g.value == "verified" ? Confidence::Verified : g.value == "probable" ? Confidence::Probable : g.value == "possible" ? Confidence::Possible : Confidence::Unverified;
                } else if (g.tag == "_ZMF_ID") p.id = g.value;
                else if (g.tag == "_ZMF_ROOT") rootPerson = "@pending@" + p.xref;
            } else if (g.level == 2) {
                ctx2 = g.tag;
                if (ctx1 == "NAME" && g.tag == "GIVN" && p.given.empty()) p.given = g.value;
                if (ctx1 == "NAME" && g.tag == "SURN" && p.surname.empty()) p.surname = g.value;
                if (ctx1 == "BIRT" && g.tag == "DATE") p.birthDate = g.value;
                if (ctx1 == "BIRT" && g.tag == "PLAC") p.birthPlace = g.value;
                if (ctx1 == "DEAT" && g.tag == "DATE") p.deathDate = g.value;
                if (ctx1 == "DEAT" && g.tag == "PLAC") p.deathPlace = g.value;
                if (ctx1 == "SOUR" && g.tag == "PAGE" && !p.sources.empty()) p.sources.back().page = g.value;
                if (ctx1 == "SOUR" && g.tag == "QUAY" && !p.sources.empty()) {
                    int q = atoi(g.value.c_str());
                    Confidence c = q >= 3 ? Confidence::Verified : q == 2 ? Confidence::Probable : q == 1 ? Confidence::Possible : Confidence::Unverified;
                    if (int(c) < int(p.confidence)) p.confidence = c;
                }
                if ((ctx1 == "NOTE") && (g.tag == "CONT" || g.tag == "CONC")) p.notes += (g.tag == "CONT" ? " " : "") + g.value;
            }
        }
        p.birthYear = parseYear(p.birthDate);
        p.deathYear = parseYear(p.deathDate);
        std::string lower = p.title + " " + p.notes + " " + p.occupation;
        for (auto& c : lower) c = (char)tolower((unsigned char)c);
        for (const char* k : {"king", "queen", "prince", "princess", "duke", "duchess", "earl", "count", "baron", "emperor", "royal"})
            if (lower.find(k) != std::string::npos) p.royal = true;
        for (const char* k : {"famous", "president", "senator", "author of", "inventor", "general"})
            if (lower.find(k) != std::string::npos) p.famous = true;
        if (p.sources.empty() && p.branch == Branch::Documented && p.confidence == Confidence::Unverified) p.branch = Branch::Unverified;
        if (!p.sources.empty() && p.confidence == Confidence::Unverified) p.confidence = Confidence::Probable;
        std::string id = addPerson(p);
        xrefToId[p.xref] = id;
        if (rootPerson == "@pending@" + p.xref) rootPerson = id;
        nIndi++;
    }
    // Pass 3: families
    for (size_t i = 0; i < lines.size(); i++) {
        if (lines[i].level != 0 || lines[i].tag != "FAM") continue;
        Family f; f.xref = lines[i].xref;
        char b[32]; snprintf(b, sizeof b, "FAM-%06d", nextFam_++); f.id = b;
        for (size_t k = i + 1; k < lines.size() && lines[k].level > 0; k++) {
            const GLine& g = lines[k];
            if (g.level == 1 && g.tag == "HUSB" && xrefToId.count(g.value)) f.husband = xrefToId[g.value];
            if (g.level == 1 && g.tag == "WIFE" && xrefToId.count(g.value)) f.wife = xrefToId[g.value];
            if (g.level == 1 && g.tag == "CHIL" && xrefToId.count(g.value)) f.children.push_back({xrefToId[g.value], "birth"});
            if (g.level == 2 && (g.tag == "_FREL" || g.tag == "_MREL" || g.tag == "PEDI") && !f.children.empty()) {
                std::string v = g.value; for (auto& c : v) c = (char)tolower((unsigned char)c);
                if (v.find("adopt") != std::string::npos) f.children.back().pedigree = "adopted";
                else if (v.find("foster") != std::string::npos) f.children.back().pedigree = "foster";
                else if (v.find("step") != std::string::npos) f.children.back().pedigree = "step";
            }
            if (g.level == 2 && g.tag == "DATE" && k > 0 && lines[k - 1].tag == "MARR") f.marriageDate = g.value;
        }
        families_[f.id] = f;
        nFam++;
    }
    // PEDI on the individual's FAMC link (GEDCOM 5.5.1 standard location)
    for (size_t i = 0; i < lines.size(); i++) {
        if (lines[i].level != 0 || lines[i].tag != "INDI") continue;
        std::string pid = xrefToId[lines[i].xref];
        for (size_t k = i + 1; k < lines.size() && lines[k].level > 0; k++) {
            if (lines[k].level == 1 && lines[k].tag == "FAMC") {
                std::string famX = lines[k].value;
                for (size_t m = k + 1; m < lines.size() && lines[m].level > 1; m++) {
                    if (lines[m].tag == "PEDI") {
                        for (auto& kv : families_) if (kv.second.xref == famX)
                            for (auto& c : kv.second.children) if (c.person == pid) {
                                std::string v = lines[m].value; for (auto& ch : v) ch = (char)tolower((unsigned char)ch);
                                c.pedigree = v;
                            }
                    }
                }
            }
        }
    }
    rebuildIndex();
    if (rootPerson.rfind("@pending@", 0) == 0 || rootPerson.empty()) rootPerson = people_.empty() ? "" : people_.begin()->first;
    int fict = 0, unver = 0, living = 0;
    time_t tt = time(nullptr); int year = localtime(&tt)->tm_year + 1900;
    for (auto& kv : people_) { if (kv.second.branch == Branch::Fictional) fict++; if (kv.second.branch == Branch::Unverified) unver++; if (kv.second.living(year)) living++; }
    report = strf("Imported %d individuals and %d families (%d unverified, %d fictional-branch, %d possibly living).", nIndi, nFam, unver, fict, living);
    ZLOG_I("GEDCOM: %s", report.c_str());
    return nIndi > 0;
}

std::string FamilyTree::exportGedcom() const {
    std::ostringstream o;
    o << "0 HEAD\n1 SOUR WORLDFAMILYTREE_RTV\n2 VERS 0.1.0\n2 NAME WorldFamilyTree RTV Network\n1 GEDC\n2 VERS 5.5.1\n2 FORM LINEAGE-LINKED\n1 CHAR UTF-8\n";
    std::map<std::string, std::string> x;
    int i = 1;
    for (auto& kv : people_) x[kv.first] = "@I" + std::to_string(i++) + "@";
    std::map<std::string, std::string> fx;
    i = 1;
    for (auto& kv : families_) fx[kv.first] = "@F" + std::to_string(i++) + "@";
    for (auto& kv : people_) {
        const Person& p = kv.second;
        o << "0 " << x[p.id] << " INDI\n1 NAME " << p.given << " /" << p.surname << "/\n";
        if (!p.sex.empty()) o << "1 SEX " << p.sex << "\n";
        if (!p.birthDate.empty() || !p.birthPlace.empty()) { o << "1 BIRT\n"; if (!p.birthDate.empty()) o << "2 DATE " << p.birthDate << "\n"; if (!p.birthPlace.empty()) o << "2 PLAC " << p.birthPlace << "\n"; }
        if (!p.deathDate.empty() || p.deceasedFlag) { o << "1 DEAT" << (p.deathDate.empty() ? " Y" : "") << "\n"; if (!p.deathDate.empty()) o << "2 DATE " << p.deathDate << "\n"; if (!p.deathPlace.empty()) o << "2 PLAC " << p.deathPlace << "\n"; }
        if (!p.title.empty()) o << "1 TITL " << p.title << "\n";
        if (!p.occupation.empty()) o << "1 OCCU " << p.occupation << "\n";
        if (!p.notes.empty()) o << "1 NOTE " << p.notes << "\n";
        for (auto& s : p.sources) { o << "1 SOUR " << s.source << "\n"; if (!s.page.empty()) o << "2 PAGE " << s.page << "\n"; }
        o << "1 _ZMF_ID " << p.id << "\n1 _ZMF_BRANCH " << branchName(p.branch) << "\n1 _ZMF_CONF " << confidenceName(p.confidence) << "\n";
        if (p.id == rootPerson) o << "1 _ZMF_ROOT Y\n";
        auto r = famcOf_.equal_range(p.id);
        for (auto it = r.first; it != r.second; ++it) {
            o << "1 FAMC " << fx.at(it->second) << "\n";
            for (auto& c : families_.at(it->second).children) if (c.person == p.id && c.pedigree != "birth") o << "2 PEDI " << c.pedigree << "\n";
        }
        auto s = famsOf_.equal_range(p.id);
        for (auto it = s.first; it != s.second; ++it) o << "1 FAMS " << fx.at(it->second) << "\n";
    }
    for (auto& kv : families_) {
        const Family& f = kv.second;
        o << "0 " << fx[f.id] << " FAM\n";
        if (!f.husband.empty()) o << "1 HUSB " << x[f.husband] << "\n";
        if (!f.wife.empty()) o << "1 WIFE " << x[f.wife] << "\n";
        if (!f.marriageDate.empty()) o << "1 MARR\n2 DATE " << f.marriageDate << "\n";
        for (auto& c : f.children) o << "1 CHIL " << x[c.person] << "\n";
    }
    o << "0 TRLR\n";
    return o.str();
}

std::vector<ParentLink> FamilyTree::parents(const std::string& id) const {
    std::vector<ParentLink> r;
    auto range = famcOf_.equal_range(id);
    for (auto it = range.first; it != range.second; ++it) {
        const Family& f = families_.at(it->second);
        bool bio = true;
        for (auto& c : f.children) if (c.person == id) bio = (c.pedigree == "birth" || c.pedigree.empty());
        if (!f.husband.empty()) r.push_back({f.husband, bio});
        if (!f.wife.empty()) r.push_back({f.wife, bio});
    }
    return r;
}

std::vector<std::pair<std::string, bool>> FamilyTree::children(const std::string& id) const {
    std::vector<std::pair<std::string, bool>> r;
    auto range = famsOf_.equal_range(id);
    for (auto it = range.first; it != range.second; ++it)
        for (auto& c : families_.at(it->second).children) r.push_back({c.person, c.pedigree == "birth" || c.pedigree.empty()});
    return r;
}

std::vector<std::string> FamilyTree::spouses(const std::string& id) const {
    std::vector<std::string> r;
    auto range = famsOf_.equal_range(id);
    for (auto it = range.first; it != range.second; ++it) {
        const Family& f = families_.at(it->second);
        std::string o = f.husband == id ? f.wife : f.husband;
        if (!o.empty()) r.push_back(o);
    }
    return r;
}

std::vector<std::string> FamilyTree::siblings(const std::string& id, bool includeHalf) const {
    std::set<std::string> out;
    auto ps = parents(id);
    for (auto& p : ps) for (auto& c : children(p.parent)) if (c.first != id) out.insert(c.first);
    if (!includeHalf) {
        std::set<std::string> full;
        for (auto& s : out) {
            auto sp = parents(s); int shared = 0;
            for (auto& a : sp) for (auto& b : ps) if (a.parent == b.parent) shared++;
            if (shared >= 2) full.insert(s);
        }
        return {full.begin(), full.end()};
    }
    return {out.begin(), out.end()};
}

std::vector<std::string> FamilyTree::biologicalNeighbors(const std::string& id) const {
    std::vector<std::string> r;
    for (auto& p : parents(id)) if (p.biological) r.push_back(p.parent);
    for (auto& c : children(id)) if (c.second) r.push_back(c.first);
    return r;
}

int FamilyTree::generationOffset(const std::string& from, const std::string& to) const {
    // BFS up (ancestors) then down (descendants)
    std::map<std::string, int> up;
    std::queue<std::string> q; q.push(from); up[from] = 0;
    while (!q.empty()) { auto c = q.front(); q.pop(); for (auto& p : parents(c)) if (!up.count(p.parent)) { up[p.parent] = up[c] + 1; q.push(p.parent); } }
    if (up.count(to)) return up[to];
    std::map<std::string, int> down; q.push(from); down[from] = 0;
    while (!q.empty()) { auto c = q.front(); q.pop(); for (auto& ch : children(c)) if (!down.count(ch.first)) { down[ch.first] = down[c] + 1; q.push(ch.first); } }
    if (down.count(to)) return -down[to];
    return 0;
}

std::string FamilyTree::relationship(const std::string& a, const std::string& b) const {
    if (a == b) return "self";
    for (auto& s : spouses(a)) if (s == b) return "spouse";
    // Ancestor maps with distances
    auto ancestors = [&](const std::string& s) {
        std::map<std::string, int> m; std::queue<std::string> q; q.push(s); m[s] = 0;
        while (!q.empty()) { auto c = q.front(); q.pop(); if (m[c] > 12) continue; for (auto& p : parents(c)) if (!m.count(p.parent)) { m[p.parent] = m[c] + 1; q.push(p.parent); } }
        return m;
    };
    auto A = ancestors(a), B = ancestors(b);
    if (A.count(b)) { int d = A[b]; return d == 1 ? "parent" : d == 2 ? "grandparent" : std::to_string(d - 2) + "x great-grandparent"; }
    if (B.count(a)) { int d = B[a]; return d == 1 ? "child" : d == 2 ? "grandchild" : std::to_string(d - 2) + "x great-grandchild"; }
    int best = 1 << 30, da = 0, db = 0;
    for (auto& kv : A) if (B.count(kv.first) && kv.second + B[kv.first] < best) { best = kv.second + B[kv.first]; da = kv.second; db = B[kv.first]; }
    if (best == (1 << 30)) return "unrelated";
    if (da == 1 && db == 1) return "sibling";
    if ((da == 1 && db == 2) || (da == 2 && db == 1)) return da == 1 ? "aunt/uncle" : "niece/nephew";
    int degree = std::min(da, db) - 1, removed = std::abs(da - db);
    static const char* ord[] = {"", "first", "second", "third", "fourth", "fifth", "sixth"};
    std::string s = std::string(degree < 7 ? ord[degree] : "distant") + " cousin";
    if (removed) s += " " + std::to_string(removed) + "x removed";
    return s;
}

Json FamilyTree::toJson() const {
    Json j = Json::object();
    Json ps = Json::array(); for (auto& kv : people_) ps.push(kv.second.toJson()); j["people"] = ps;
    Json fs = Json::array();
    for (auto& kv : families_) {
        Json f; f["id"] = kv.second.id; f["husband"] = kv.second.husband; f["wife"] = kv.second.wife; f["marriage"] = kv.second.marriageDate;
        Json c = Json::array(); for (auto& ch : kv.second.children) { Json o; o["person"] = ch.person; o["pedigree"] = ch.pedigree; c.push(o); }
        f["children"] = c; fs.push(f);
    }
    j["families"] = fs; j["root"] = rootPerson;
    return j;
}

void FamilyTree::fromJson(const Json& j) {
    clear();
    for (auto& p : j.get("people").items()) addPerson(Person::fromJson(p));
    for (auto& f : j.get("families").items()) {
        Family fm; fm.id = f.get("id").str(); fm.husband = f.get("husband").str(); fm.wife = f.get("wife").str(); fm.marriageDate = f.get("marriage").str();
        for (auto& c : f.get("children").items()) fm.children.push_back({c.get("person").str(), c.get("pedigree").str("birth")});
        int n = 0; if (sscanf(fm.id.c_str(), "FAM-%d", &n) == 1) nextFam_ = std::max(nextFam_, n + 1);
        families_[fm.id] = fm;
    }
    rootPerson = j.get("root").str();
    rebuildIndex();
}

} // namespace zmf
