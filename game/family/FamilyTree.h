// WorldFamilyTree - genealogy database with GEDCOM 5.5.1 import/export.
//
// Documented genealogy (names, dates, places, sources, confidence) is kept strictly
// separate from entertainment data (simulated personalities, avatars, voices),
// which lives in CharacterProfile / VoiceProfile records keyed by the person id.
#pragma once
#include <string>
#include <vector>
#include <map>
#include <set>
#include "core/Json.h"

namespace zmf {

enum class Branch { Documented, Unverified, Fictional };   // fictional = mythology/fantasy, never mixed with verified data
enum class Confidence { Verified, Probable, Possible, Unverified };

struct Citation { std::string source, page, note; };

struct Person {
    std::string id;              // permanent character identifier, e.g. "WFT-000042"
    std::string xref;            // GEDCOM xref (@I12@) from the import
    std::string given, surname, sex;  // sex: M/F/U as recorded
    std::string birthDate, birthPlace, deathDate, deathPlace;
    int birthYear = 0, deathYear = 0;
    std::string title, occupation, notes;
    std::vector<Citation> sources;
    Confidence confidence = Confidence::Unverified;
    Branch branch = Branch::Documented;
    bool royal = false, famous = false;
    bool deceasedFlag = false;   // explicit DEAT without date
    // Owner authorisations (stored with the genealogy record, entered by the owner)
    bool likenessConsent = false, voiceConsent = false, castApproved = false;
    std::vector<std::string> photos, recordings;
    std::string fullName() const { return given.empty() ? surname : (surname.empty() ? given : given + " " + surname); }
    bool living(int currentYear) const;
    Json toJson() const;
    static Person fromJson(const Json& j);
};

struct ChildLink { std::string person; std::string pedigree = "birth"; };   // birth, adopted, foster, step, sealing
struct Family {
    std::string id, xref;
    std::string husband, wife;
    std::vector<ChildLink> children;
    std::string marriageDate;
};

struct ParentLink { std::string parent; bool biological; };

class FamilyTree {
public:
    // GEDCOM
    bool importGedcom(const std::string& text, std::string& report);
    std::string exportGedcom() const;

    Person* person(const std::string& id);
    const Person* person(const std::string& id) const;
    const std::map<std::string, Person>& people() const { return people_; }
    std::map<std::string, Person>& people() { return people_; }
    const std::map<std::string, Family>& families() const { return families_; }
    std::string addPerson(Person p);             // assigns permanent id if empty
    std::string addFamily(const std::string& husband, const std::string& wife, const std::vector<ChildLink>& kids);

    std::vector<ParentLink> parents(const std::string& id) const;
    std::vector<std::pair<std::string, bool>> children(const std::string& id) const;  // (child, biological)
    std::vector<std::string> spouses(const std::string& id) const;
    std::vector<std::string> siblings(const std::string& id, bool includeHalf = true) const;
    std::vector<std::string> biologicalNeighbors(const std::string& id) const;  // parents + children (biological only)
    // Relationship label between two people ("sibling", "first cousin", "grandparent", ...)
    std::string relationship(const std::string& a, const std::string& b) const;
    int generationOffset(const std::string& from, const std::string& to) const;  // +N ancestor, -N descendant, 0 same/unknown

    std::string rootPerson;                      // the owner's "home person" (VoiceDNA Anchor 001)
    Json toJson() const;
    void fromJson(const Json& j);
    void clear() { people_.clear(); families_.clear(); nextId_ = 1; }
    size_t size() const { return people_.size(); }
    std::string branchName(Branch b) const;

private:
    std::map<std::string, Person> people_;
    std::map<std::string, Family> families_;
    std::multimap<std::string, std::string> famsOf_, famcOf_;   // person -> family
    void rebuildIndex();
    int nextId_ = 1, nextFam_ = 1;
};

int parseYear(const std::string& gedDate);
const char* confidenceName(Confidence c);
const char* branchName(Branch b);

} // namespace zmf
