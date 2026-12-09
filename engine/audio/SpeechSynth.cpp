#include "SpeechSynth.h"
#include "../core/Rng.h"
#include "../core/Math.h"
#include <map>
#include <unordered_map>
#include <cmath>
#include <cctype>
#include <algorithm>
#include <set>
#include <cstring>

namespace zmf {

Json VoiceParams::toJson() const {
    Json j = Json::object();
    j["pitchHz"] = pitchHz; j["pitchRange"] = pitchRange; j["formantScale"] = formantScale; j["brightness"] = brightness;
    j["breathiness"] = breathiness; j["rate"] = rate; j["jitter"] = jitter; j["shimmer"] = shimmer; j["nasality"] = nasality;
    j["vibrato"] = vibrato; j["creak"] = creak; j["f1Shift"] = f1Shift; j["f2Shift"] = f2Shift; j["pauseScale"] = pauseScale;
    j["emphasis"] = emphasis; j["seed"] = (double)(seed & 0xFFFFFFFFFFFFull);
    return j;
}
VoiceParams VoiceParams::fromJson(const Json& j) {
    VoiceParams v;
    v.pitchHz = j.get("pitchHz").f(v.pitchHz); v.pitchRange = j.get("pitchRange").f(v.pitchRange);
    v.formantScale = j.get("formantScale").f(v.formantScale); v.brightness = j.get("brightness").f(v.brightness);
    v.breathiness = j.get("breathiness").f(v.breathiness); v.rate = j.get("rate").f(v.rate); v.jitter = j.get("jitter").f(v.jitter);
    v.shimmer = j.get("shimmer").f(v.shimmer); v.nasality = j.get("nasality").f(v.nasality); v.vibrato = j.get("vibrato").f(v.vibrato);
    v.creak = j.get("creak").f(v.creak); v.f1Shift = j.get("f1Shift").f(v.f1Shift); v.f2Shift = j.get("f2Shift").f(v.f2Shift);
    v.pauseScale = j.get("pauseScale").f(v.pauseScale); v.emphasis = j.get("emphasis").f(v.emphasis);
    v.seed = (uint64_t)j.get("seed").num(1);
    return v;
}

namespace {

enum PType { PV, PD, PA, PN, PF, PS, PH_, PP };
struct Phone {
    const char* sym; PType type;
    float f1, f2, f3;        // target (or start for diphthongs / locus for consonants)
    float g1, g2, g3;        // diphthong end target
    float dur;               // ms
    bool voiced;
    float fricF, fricBW, fricAmp;
    float burstF;            // stops
    float open, round;       // viseme
};

const Phone PHONES[] = {
    {"AA", PV, 730, 1090, 2440, 0, 0, 0, 125, true, 0, 0, 0, 0, 0.95f, 0.1f},
    {"AE", PV, 660, 1720, 2410, 0, 0, 0, 115, true, 0, 0, 0, 0, 0.85f, 0.0f},
    {"AH", PV, 620, 1220, 2550, 0, 0, 0, 90, true, 0, 0, 0, 0, 0.7f, 0.1f},
    {"AO", PV, 570, 840, 2410, 0, 0, 0, 120, true, 0, 0, 0, 0, 0.75f, 0.6f},
    {"EH", PV, 530, 1840, 2480, 0, 0, 0, 95, true, 0, 0, 0, 0, 0.6f, 0.0f},
    {"ER", PV, 490, 1350, 1690, 0, 0, 0, 120, true, 0, 0, 0, 0, 0.45f, 0.3f},
    {"IH", PV, 390, 1990, 2550, 0, 0, 0, 80, true, 0, 0, 0, 0, 0.35f, 0.0f},
    {"IY", PV, 280, 2250, 2890, 0, 0, 0, 110, true, 0, 0, 0, 0, 0.25f, 0.0f},
    {"UH", PV, 440, 1020, 2240, 0, 0, 0, 85, true, 0, 0, 0, 0, 0.4f, 0.6f},
    {"UW", PV, 310, 870, 2240, 0, 0, 0, 115, true, 0, 0, 0, 0, 0.3f, 0.9f},
    {"AX", PV, 500, 1500, 2500, 0, 0, 0, 55, true, 0, 0, 0, 0, 0.4f, 0.1f},
    {"EY", PD, 480, 1720, 2520, 300, 2200, 2850, 165, true, 0, 0, 0, 0, 0.5f, 0.0f},
    {"AY", PD, 680, 1200, 2550, 310, 2150, 2850, 190, true, 0, 0, 0, 0, 0.8f, 0.0f},
    {"OW", PD, 550, 960, 2400, 340, 880, 2250, 170, true, 0, 0, 0, 0, 0.55f, 0.8f},
    {"AW", PD, 700, 1180, 2450, 400, 900, 2300, 190, true, 0, 0, 0, 0, 0.85f, 0.6f},
    {"OY", PD, 550, 880, 2400, 330, 2100, 2800, 200, true, 0, 0, 0, 0, 0.6f, 0.6f},
    {"L", PA, 360, 1100, 2700, 0, 0, 0, 65, true, 0, 0, 0, 0, 0.3f, 0.0f},
    {"R", PA, 420, 1250, 1600, 0, 0, 0, 65, true, 0, 0, 0, 0, 0.3f, 0.5f},
    {"W", PA, 300, 650, 2200, 0, 0, 0, 55, true, 0, 0, 0, 0, 0.15f, 0.95f},
    {"Y", PA, 280, 2150, 2900, 0, 0, 0, 55, true, 0, 0, 0, 0, 0.2f, 0.0f},
    {"M", PN, 270, 1100, 2200, 0, 0, 0, 70, true, 0, 0, 0, 0, 0.0f, 0.0f},
    {"N", PN, 270, 1550, 2600, 0, 0, 0, 65, true, 0, 0, 0, 0, 0.15f, 0.0f},
    {"NG", PN, 270, 2000, 2600, 0, 0, 0, 75, true, 0, 0, 0, 0, 0.2f, 0.0f},
    {"F", PF, 340, 1100, 2300, 0, 0, 0, 95, false, 6000, 3500, 0.22f, 0, 0.1f, 0.0f},
    {"TH", PF, 320, 1400, 2600, 0, 0, 0, 90, false, 5500, 4000, 0.18f, 0, 0.2f, 0.0f},
    {"S", PF, 320, 1450, 2600, 0, 0, 0, 100, false, 6800, 1800, 0.5f, 0, 0.15f, 0.0f},
    {"SH", PF, 300, 1850, 2500, 0, 0, 0, 105, false, 3000, 1300, 0.55f, 0, 0.2f, 0.5f},
    {"H", PH_, 500, 1500, 2500, 0, 0, 0, 60, false, 0, 0, 0, 0, 0.4f, 0.0f},
    {"V", PF, 340, 1100, 2300, 0, 0, 0, 65, true, 6000, 3500, 0.12f, 0, 0.1f, 0.0f},
    {"DH", PF, 320, 1400, 2600, 0, 0, 0, 50, true, 5500, 4000, 0.08f, 0, 0.2f, 0.0f},
    {"Z", PF, 320, 1450, 2600, 0, 0, 0, 80, true, 6800, 1800, 0.3f, 0, 0.15f, 0.0f},
    {"ZH", PF, 300, 1850, 2500, 0, 0, 0, 80, true, 3000, 1300, 0.3f, 0, 0.2f, 0.5f},
    {"P", PS, 300, 900, 2100, 0, 0, 0, 60, false, 0, 0, 0, 900, 0.0f, 0.0f},
    {"B", PS, 300, 900, 2100, 0, 0, 0, 55, true, 0, 0, 0, 900, 0.0f, 0.0f},
    {"T", PS, 300, 1700, 2600, 0, 0, 0, 55, false, 0, 0, 0, 4200, 0.15f, 0.0f},
    {"D", PS, 300, 1700, 2600, 0, 0, 0, 50, true, 0, 0, 0, 4200, 0.15f, 0.0f},
    {"K", PS, 300, 1900, 2300, 0, 0, 0, 60, false, 0, 0, 0, 2000, 0.2f, 0.0f},
    {"G", PS, 300, 1900, 2300, 0, 0, 0, 55, true, 0, 0, 0, 2000, 0.2f, 0.0f},
    {"CH", PS, 300, 1850, 2500, 0, 0, 0, 55, false, 3000, 1300, 0.55f, 3000, 0.2f, 0.4f},
    {"JH", PS, 300, 1850, 2500, 0, 0, 0, 50, true, 3000, 1300, 0.35f, 3000, 0.2f, 0.4f},
    {"_", PP, 500, 1500, 2500, 0, 0, 0, 0, false, 0, 0, 0, 0, 0.0f, 0.0f},
};

const Phone* findPhone(const std::string& s) {
    static std::unordered_map<std::string, const Phone*> m = [] {
        std::unordered_map<std::string, const Phone*> r;
        for (auto& p : PHONES) r[p.sym] = &p;
        return r;
    }();
    auto it = m.find(s);
    return it == m.end() ? nullptr : it->second;
}

// Lexicon of frequent words (ARPAbet without stress). Letter-to-sound rules cover the rest.
const char* LEXICON =
    "a:AX|the:DH AX|of:AH V|to:T UW|and:AE N D|in:IH N|is:IH Z|it:IH T|you:Y UW|that:DH AE T|he:H IY|she:SH IY|was:W AA Z|for:F AO R|"
    "on:AA N|are:AA R|with:W IH DH|as:AE Z|i:AY|his:H IH Z|they:DH EY|be:B IY|at:AE T|one:W AH N|have:H AE V|this:DH IH S|from:F R AH M|"
    "or:AO R|had:H AE D|by:B AY|not:N AA T|but:B AH T|what:W AH T|all:AO L|were:W ER|we:W IY|when:W EH N|your:Y AO R|can:K AE N|said:S EH D|"
    "there:DH EH R|use:Y UW Z|an:AE N|each:IY CH|which:W IH CH|do:D UW|how:H AW|their:DH EH R|if:IH F|will:W IH L|up:AH P|other:AH DH ER|"
    "about:AX B AW T|out:AW T|many:M EH N IY|then:DH EH N|them:DH EH M|these:DH IY Z|so:S OW|some:S AH M|her:H ER|would:W UH D|make:M EY K|"
    "like:L AY K|him:H IH M|into:IH N T UW|time:T AY M|has:H AE Z|look:L UH K|two:T UW|more:M AO R|go:G OW|see:S IY|no:N OW|way:W EY|"
    "could:K UH D|people:P IY P AX L|my:M AY|than:DH AE N|first:F ER S T|been:B IH N|who:H UW|its:IH T S|now:N AW|find:F AY N D|"
    "down:D AW N|day:D EY|did:D IH D|get:G EH T|come:K AH M|made:M EY D|may:M EY|part:P AA R T|over:OW V ER|say:S EY|great:G R EY T|"
    "where:W EH R|help:H EH L P|through:TH R UW|much:M AH CH|before:B IH F AO R|right:R AY T|too:T UW|means:M IY N Z|old:OW L D|any:EH N IY|"
    "same:S EY M|tell:T EH L|very:V EH R IY|just:JH AH S T|why:W AY|ask:AE S K|went:W EH N T|men:M EH N|read:R IY D|need:N IY D|"
    "house:H AW S|world:W ER L D|family:F AE M AX L IY|game:G EY M|play:P L EY|playing:P L EY IH NG|win:W IH N|won:W AH N|lose:L UW Z|"
    "week:W IY K|vote:V OW T|votes:V OW T S|voting:V OW T IH NG|evict:IH V IH K T|evicted:IH V IH K T IH D|eviction:IH V IH K SH AX N|"
    "alliance:AX L AY AX N S|nominate:N AA M IH N EY T|nominated:N AA M IH N EY T IH D|nominations:N AA M IH N EY SH AX N Z|"
    "block:B L AA K|veto:V IY T OW|power:P AW ER|head:H EH D|household:H AW S H OW L D|competition:K AA M P AX T IH SH AX N|"
    "trust:T R AH S T|friend:F R EH N D|friends:F R EH N D Z|think:TH IH NG K|know:N OW|really:R IY L IY|want:W AA N T|honestly:AA N AX S T L IY|"
    "okay:OW K EY|ok:OW K EY|yeah:Y AE|yes:Y EH S|hey:H EY|hi:H AY|hello:H EH L OW|good:G UH D|morning:M AO R N IH NG|night:N AY T|"
    "love:L AH V|food:F UW D|eat:IY T|cook:K UH K|cooking:K UH K IH NG|breakfast:B R EH K F AX S T|dinner:D IH N ER|lunch:L AH N CH|"
    "pool:P UW L|sleep:S L IY P|tired:T AY ER D|work:W ER K|working:W ER K IH NG|together:T AX G EH DH ER|safe:S EY F|target:T AA R G IH T|"
    "move:M UW V|big:B IH G|little:L IH T AX L|threat:TH R EH T|jury:JH UH R IY|final:F AY N AX L|winner:W IH N ER|money:M AH N IY|"
    "season:S IY Z AX N|everyone:EH V R IY W AH N|everybody:EH V R IY B AA D IY|something:S AH M TH IH NG|nothing:N AH TH IH NG|"
    "anything:EH N IY TH IH NG|thing:TH IH NG|things:TH IH NG Z|feel:F IY L|feeling:F IY L IH NG|sure:SH UH R|sorry:S AA R IY|"
    "thank:TH AE NG K|thanks:TH AE NG K S|please:P L IY Z|let:L EH T|lets:L EH T S|keep:K IY P|stay:S T EY|leave:L IY V|going:G OW IH NG|"
    "gonna:G AA N AX|wanna:W AA N AX|gotta:G AA T AX|maybe:M EY B IY|because:B IH K AA Z|cause:K AA Z|though:DH OW|thought:TH AO T|"
    "said:S EH D|told:T OW L D|heard:H ER D|hear:H IY R|listen:L IH S AX N|talk:T AO K|talking:T AO K IH NG|talked:T AO K T|"
    "should:SH UH D|does:D AH Z|doesnt:D AH Z AX N T|dont:D OW N T|cant:K AE N T|wont:W OW N T|im:AY M|youre:Y AO R|were:W ER|"
    "theyre:DH EH R|ive:AY V|ill:AY L|its:IH T S|thats:DH AE T S|whats:W AH T S|isnt:IH Z AX N T|didnt:D IH D AX N T|"
    "back:B AE K|after:AE F T ER|again:AX G EH N|against:AX G EH N S T|still:S T IH L|ever:EH V ER|never:N EH V ER|always:AO L W EY Z|"
    "only:OW N L IY|also:AO L S OW|even:IY V AX N|here:H IY R|tonight:T AX N AY T|today:T AX D EY|tomorrow:T AX M AA R OW|"
    "man:M AE N|woman:W UH M AX N|guy:G AY|guys:G AY Z|girl:G ER L|kind:K AY N D|nice:N AY S|crazy:K R EY Z IY|funny:F AH N IY|"
    "happy:H AE P IY|sad:S AE D|mad:M AE D|angry:AE NG G R IY|scared:S K EH R D|worried:W ER IY D|excited:IH K S AY T IH D|"
    "grandma:G R AE N M AA|grandmother:G R AE N M AH DH ER|grandfather:G R AE N F AA DH ER|mother:M AH DH ER|father:F AA DH ER|"
    "brother:B R AH DH ER|sister:S IH S T ER|cousin:K AH Z AX N|uncle:AH NG K AX L|aunt:AE N T|history:H IH S T ER IY|"
    "generations:JH EH N ER EY SH AX N Z|generation:JH EH N ER EY SH AX N|tree:T R IY|story:S T AO R IY|stories:S T AO R IY Z|"
    "big:B IH G|brother:B R AH DH ER|diary:D AY AX R IY|room:R UW M|key:K IY|keys:K IY Z|ceremony:S EH R AX M OW N IY|"
    "number:N AH M B ER|side:S AY D|plan:P L AE N|deal:D IY L|final:F AY N AX L|two:T UW|three:TH R IY|four:F AO R|five:F AY V|"
    "six:S IH K S|seven:S EH V AX N|eight:EY T|nine:N AY N|ten:T EH N|eleven:IH L EH V AX N|twelve:T W EH L V|twenty:T W EH N T IY|"
    "thirty:TH ER T IY|forty:F AO R T IY|fifty:F IH F T IY|hundred:H AH N D R AX D|zero:Z IH R OW|"
    "decision:D IH S IH ZH AX N|decided:D IH S AY D IH D|choose:CH UW Z|chose:CH OW Z|use:Y UW Z|using:Y UW Z IH NG|"
    "meeting:M IY T IH NG|ready:R EH D IY|everything:EH V R IY TH IH NG|person:P ER S AX N|whole:H OW L|other:AH DH ER|"
    "loyal:L OY AX L|loyalty:L OY AX L T IY|secret:S IY K R AX T|blindside:B L AY N D S AY D|campaign:K AE M P EY N|"
    "hoh:EY CH OW EY CH|pov:P IY OW V IY|rtv:AA R T IY V IY|jarvis:JH AA R V IH S|zmf:Z EH D EH M EH F|";

std::unordered_map<std::string, std::vector<std::string>>& lexicon() {
    static std::unordered_map<std::string, std::vector<std::string>> m = [] {
        std::unordered_map<std::string, std::vector<std::string>> r;
        std::string s(LEXICON);
        size_t p = 0;
        while (p < s.size()) {
            size_t bar = s.find('|', p); if (bar == std::string::npos) bar = s.size();
            std::string e = s.substr(p, bar - p);
            size_t c = e.find(':');
            if (c != std::string::npos) {
                std::vector<std::string> ph; std::string cur;
                for (char ch : e.substr(c + 1)) { if (ch == ' ') { if (!cur.empty()) ph.push_back(cur); cur.clear(); } else cur += ch; }
                if (!cur.empty()) ph.push_back(cur);
                r[e.substr(0, c)] = ph;
            }
            p = bar + 1;
        }
        return r;
    }();
    return m;
}

bool isVowelCh(char c) { return c == 'a' || c == 'e' || c == 'i' || c == 'o' || c == 'u'; }

// Letter-to-sound rules (simplified English orthography).
std::vector<std::string> letterToSound(const std::string& w) {
    std::vector<std::string> out;
    size_t n = w.size();
    auto at = [&](size_t i) -> char { return i < n ? w[i] : '\0'; };
    auto starts = [&](size_t i, const char* s) { size_t l = strlen(s); return w.compare(i, l, s) == 0; };
    auto add = [&](std::initializer_list<const char*> ph) { for (auto p : ph) out.push_back(p); };
    // magic-e detection: final e preceded by consonant preceded by vowel
    bool magicE = n >= 3 && w[n - 1] == 'e' && !isVowelCh(w[n - 2]) && isVowelCh(w[n - 3]) && !(n >= 4 && isVowelCh(w[n - 4]));
    bool magicEs = n >= 4 && (w.compare(n - 2, 2, "es") == 0 || w.compare(n - 2, 2, "ed") == 0) && !isVowelCh(w[n - 3]) && isVowelCh(w[n - 4]) && !(n >= 5 && isVowelCh(w[n - 5]));
    size_t magicVowel = magicE ? n - 3 : (magicEs ? n - 4 : std::string::npos);
    for (size_t i = 0; i < n;) {
        char c = w[i];
        if (starts(i, "tion")) { add({"SH", "AX", "N"}); i += 4; continue; }
        if (starts(i, "sion")) { add({i > 0 && isVowelCh(at(i - 1)) ? "ZH" : "SH", "AX", "N"}); i += 4; continue; }
        if (starts(i, "ture")) { add({"CH", "ER"}); i += 4; continue; }
        if (starts(i, "ough")) { add({"AO"}); i += 4; continue; }
        if (starts(i, "augh")) { add({"AO"}); i += 4; continue; }
        if (starts(i, "eigh")) { add({"EY"}); i += 4; continue; }
        if (starts(i, "igh")) { add({"AY"}); i += 3; continue; }
        if (starts(i, "tch")) { add({"CH"}); i += 3; continue; }
        if (starts(i, "dge")) { add({"JH"}); i += 3; continue; }
        if (starts(i, "air")) { add({"EH", "R"}); i += 3; continue; }
        if (i == 0 && starts(i, "kn")) { add({"N"}); i += 2; continue; }
        if (i == 0 && starts(i, "wr")) { add({"R"}); i += 2; continue; }
        if (starts(i, "mb") && i + 2 == n) { add({"M"}); i += 2; continue; }
        if (starts(i, "th")) { add({"TH"}); i += 2; continue; }
        if (starts(i, "sh")) { add({"SH"}); i += 2; continue; }
        if (starts(i, "ch")) { add({"CH"}); i += 2; continue; }
        if (starts(i, "ph")) { add({"F"}); i += 2; continue; }
        if (starts(i, "wh")) { add({"W"}); i += 2; continue; }
        if (starts(i, "ck")) { add({"K"}); i += 2; continue; }
        if (starts(i, "ng")) { add({"NG"}); i += 2; if (at(i) == 'e' || at(i) == 'i') {} continue; }
        if (starts(i, "nk")) { add({"NG", "K"}); i += 2; continue; }
        if (starts(i, "qu")) { add({"K", "W"}); i += 2; continue; }
        if (starts(i, "gh")) { if (i == 0) add({"G"}); i += 2; continue; }
        if (starts(i, "ee")) { add({"IY"}); i += 2; continue; }
        if (starts(i, "ea")) { add({"IY"}); i += 2; continue; }
        if (starts(i, "oo")) { add({"UW"}); i += 2; continue; }
        if (starts(i, "ou")) { add({"AW"}); i += 2; continue; }
        if (starts(i, "ow")) { add({i + 2 >= n ? "OW" : "AW"}); i += 2; continue; }
        if (starts(i, "ai") || starts(i, "ay")) { add({"EY"}); i += 2; continue; }
        if (starts(i, "oa")) { add({"OW"}); i += 2; continue; }
        if (starts(i, "oi") || starts(i, "oy")) { add({"OY"}); i += 2; continue; }
        if (starts(i, "au") || starts(i, "aw")) { add({"AO"}); i += 2; continue; }
        if (starts(i, "ie")) { add({i + 2 >= n && n <= 4 ? "AY" : "IY"}); i += 2; continue; }
        if (starts(i, "ei")) { add({"EY"}); i += 2; continue; }
        if (starts(i, "ey")) { add({i + 2 >= n ? "IY" : "EY"}); i += 2; continue; }
        if (starts(i, "ue") || starts(i, "ew")) { add({"UW"}); i += 2; continue; }
        if (starts(i, "ar")) { add({"AA", "R"}); i += 2; continue; }
        if (starts(i, "or")) { add({"AO", "R"}); i += 2; continue; }
        if (starts(i, "er") || starts(i, "ir") || starts(i, "ur")) { add({"ER"}); i += 2; continue; }
        if (starts(i, "ed") && i + 2 == n && i >= 2) {
            char p = at(i - 1);
            if (p == 't' || p == 'd') add({"IH", "D"});
            else if (p == 'p' || p == 'k' || p == 's' || p == 'f' || p == 'x' || p == 'h') add({"T"});
            else add({"D"});
            i += 2; continue;
        }
        if (starts(i, "es") && i + 2 == n && i >= 2) {
            char p = at(i - 1);
            if (p == 's' || p == 'x' || p == 'z' || p == 'h') { add({"IH", "Z"}); i += 2; continue; }
        }
        if (i + 1 < n && c == w[i + 1] && !isVowelCh(c)) { i++; continue; } // double consonant
        switch (c) {
            case 'a': add({i == magicVowel ? "EY" : (i + 1 == n ? "AX" : "AE")}); break;
            case 'e':
                if (i + 1 == n && n > 2) break;      // silent final e
                if (i + 1 == n) { add({"IY"}); break; }
                if (i == magicVowel) { add({"IY"}); break; }
                if (magicEs && i == n - 2) break;
                add({"EH"}); break;
            case 'i': add({i == magicVowel ? "AY" : "IH"}); break;
            case 'o': add({i == magicVowel ? "OW" : (i + 1 == n ? "OW" : "AA")}); break;
            case 'u': add({i == magicVowel ? "UW" : "AH"}); break;
            case 'y':
                if (i == 0) add({"Y"});
                else if (i + 1 == n) add({n <= 3 ? "AY" : "IY"});
                else add({"IH"});
                break;
            case 'b': add({"B"}); break;
            case 'c': add({(at(i + 1) == 'e' || at(i + 1) == 'i' || at(i + 1) == 'y') ? "S" : "K"}); break;
            case 'd': add({"D"}); break;
            case 'f': add({"F"}); break;
            case 'g': add({(at(i + 1) == 'e' || at(i + 1) == 'y') && i > 0 ? "JH" : "G"}); break;
            case 'h': add({"H"}); break;
            case 'j': add({"JH"}); break;
            case 'k': add({"K"}); break;
            case 'l': add({"L"}); break;
            case 'm': add({"M"}); break;
            case 'n': add({"N"}); break;
            case 'p': add({"P"}); break;
            case 'r': add({"R"}); break;
            case 's':
                if (i + 1 == n && i > 0 && !strchr("ptkf", at(i - 1))) add({"Z"});
                else if (i > 0 && i + 1 < n && isVowelCh(at(i - 1)) && isVowelCh(at(i + 1))) add({"Z"});
                else add({"S"});
                break;
            case 't': add({"T"}); break;
            case 'v': add({"V"}); break;
            case 'w': add({"W"}); break;
            case 'x': add({"K", "S"}); break;
            case 'z': add({"Z"}); break;
            default: break;
        }
        i++;
    }
    if (out.empty()) out.push_back("AX");
    return out;
}

const char* ONES[] = {"zero", "one", "two", "three", "four", "five", "six", "seven", "eight", "nine", "ten", "eleven", "twelve",
                      "thirteen", "fourteen", "fifteen", "sixteen", "seventeen", "eighteen", "nineteen"};
const char* TENS[] = {"", "", "twenty", "thirty", "forty", "fifty", "sixty", "seventy", "eighty", "ninety"};
std::string numberWords(long v) {
    if (v < 0) return "minus " + numberWords(-v);
    if (v < 20) return ONES[v];
    if (v < 100) return std::string(TENS[v / 10]) + (v % 10 ? std::string(" ") + ONES[v % 10] : "");
    if (v < 1000) return std::string(ONES[v / 100]) + " hundred" + (v % 100 ? " " + numberWords(v % 100) : "");
    if (v < 1000000) return numberWords(v / 1000) + " thousand" + (v % 1000 ? " " + numberWords(v % 1000) : "");
    return numberWords(v / 1000000) + " million" + (v % 1000000 ? " " + numberWords(v % 1000000) : "");
}

const std::set<std::string>& functionWords() {
    static std::set<std::string> s = {"a", "the", "of", "to", "and", "in", "is", "it", "you", "that", "he", "she", "was", "for", "on", "are",
                                      "with", "as", "i", "his", "they", "be", "at", "this", "from", "or", "had", "by", "but", "we", "an",
                                      "my", "your", "me", "him", "her", "them", "our", "its", "im", "do", "so", "if", "just", "were", "been"};
    return s;
}

struct Token { std::string word; char punct = 0; };

std::vector<Token> tokenize(const std::string& text) {
    std::vector<Token> toks;
    std::string cur;
    auto flush = [&] {
        if (cur.empty()) return;
        bool digits = std::all_of(cur.begin(), cur.end(), ::isdigit);
        if (digits && cur.size() < 9) {
            std::string nw = numberWords(std::stol(cur));
            std::string w;
            for (char c : nw + " ") { if (c == ' ') { if (!w.empty()) toks.push_back({w, 0}); w.clear(); } else w += c; }
        } else toks.push_back({cur, 0});
        cur.clear();
    };
    for (unsigned char c : text) {
        if (std::isalnum(c)) cur += (char)std::tolower(c);
        else if (c == '\'') continue; // don't -> dont
        else {
            flush();
            if (strchr(".,!?;:", c) && !toks.empty()) toks.back().punct = (char)c;
            if (c == '-' && !toks.empty() && !toks.back().punct) toks.back().punct = ' ';
        }
    }
    flush();
    if (!toks.empty() && !toks.back().punct) toks.back().punct = '.';
    return toks;
}

struct Seg {
    const Phone* ph;
    float dur;          // seconds
    bool stressed = false, accent = false;
    bool release = false; // stop release portion
    float pitchMul = 1.f;
    int phrase = 0;
};

class Resonator {
public:
    void set(float f, float bw, float sr) {
        float c = -std::exp(-2 * PI * bw / sr);
        float b = 2 * std::exp(-PI * bw / sr) * std::cos(2 * PI * f / sr);
        A_ = 1 - b - c; B_ = b; C_ = c;
    }
    float tick(float x) { float y = A_ * x + B_ * y1_ + C_ * y2_; y2_ = y1_; y1_ = y; return y; }
    // Gain at frequency f (used to normalise noise-branch resonators to unity peak gain).
    float gainAt(float f, float sr) const {
        float w = 2 * PI * f / sr;
        float re = 1 - B_ * std::cos(w) - C_ * std::cos(2 * w), im = B_ * std::sin(w) + C_ * std::sin(2 * w);
        return std::fabs(A_) / std::max(1e-6f, std::sqrt(re * re + im * im));
    }
private:
    float A_ = 1, B_ = 0, C_ = 0, y1_ = 0, y2_ = 0;
};

std::vector<Seg> planSegments(const std::string& text, const VoiceParams& v, SpeechStyle style, std::vector<char>& phraseEnds) {
    std::vector<Seg> segs;
    auto toks = tokenize(text);
    const Phone* pause = findPhone("_");
    float rate = std::max(0.4f, v.rate) * (style == SpeechStyle::Excited || style == SpeechStyle::Angry ? 1.12f : style == SpeechStyle::Sad || style == SpeechStyle::Calm ? 0.88f : style == SpeechStyle::Whisper ? 0.92f : 1.f);
    int phrase = 0;
    segs.push_back({pause, 0.06f});
    for (size_t ti = 0; ti < toks.size(); ti++) {
        auto& t = toks[ti];
        std::vector<std::string> phs;
        auto it = lexicon().find(t.word);
        phs = it != lexicon().end() ? it->second : letterToSound(t.word);
        bool content = !functionWords().count(t.word) && t.word.size() > 2;
        bool firstVowel = true;
        for (auto& p : phs) {
            const Phone* ph = findPhone(p);
            if (!ph) continue;
            Seg s{ph, ph->dur / 1000.f / rate};
            if (ph->type == PV || ph->type == PD) {
                if (firstVowel && content) { s.stressed = true; s.accent = true; s.dur *= 1.25f; }
                else if (!content) s.dur *= 0.8f;
                firstVowel = false;
            }
            s.phrase = phrase;
            if (ph->type == PS) {
                segs.push_back(s);
                Seg r = s; r.release = true; r.dur = (ph->voiced ? 0.02f : 0.045f) / rate;
                if (std::string(ph->sym) == "CH" || std::string(ph->sym) == "JH") r.dur = 0.08f / rate;
                segs.push_back(r);
            } else segs.push_back(s);
        }
        // Phrase-final lengthening
        for (int k = (int)segs.size() - 1; k >= 0 && t.punct && t.punct != ' '; k--) {
            if (segs[k].ph->type == PV || segs[k].ph->type == PD) { segs[k].dur *= 1.35f; break; }
        }
        if (t.punct == '.' || t.punct == '!' || t.punct == '?' || t.punct == ';' || t.punct == ':') {
            phraseEnds.push_back(t.punct);
            segs.push_back({pause, 0.32f * v.pauseScale / rate});
            segs.back().phrase = phrase;
            phrase++;
        } else if (t.punct == ',') {
            phraseEnds.push_back(',');
            segs.push_back({pause, 0.17f * v.pauseScale / rate});
            segs.back().phrase = phrase;
            phrase++;
        } else segs.push_back({pause, 0.0f});
    }
    if (phraseEnds.size() < (size_t)phrase + 1) phraseEnds.push_back('.');
    return segs;
}

} // namespace

std::vector<std::string> FormantSynth::phonemize(const std::string& text) {
    std::vector<std::string> out;
    for (auto& t : tokenize(text)) {
        auto it = lexicon().find(t.word);
        auto ph = it != lexicon().end() ? it->second : letterToSound(t.word);
        out.insert(out.end(), ph.begin(), ph.end());
        out.push_back("|");
    }
    return out;
}

float FormantSynth::estimateDuration(const std::string& text, float rate) {
    VoiceParams v; v.rate = rate;
    std::vector<char> pe;
    float d = 0;
    for (auto& s : planSegments(text, v, SpeechStyle::Normal, pe)) d += s.dur;
    return d + 0.05f;
}

AudioClipPtr FormantSynth::synthesize(const SpeechRequest& req) {
    const VoiceParams& v = req.voice;
    std::vector<char> phraseEnds;
    std::vector<Seg> segs = planSegments(req.text, v, req.style, phraseEnds);
    auto clip = std::make_shared<AudioClip>();
    const float SR = (float)AUDIO_RATE;
    float total = 0;
    for (auto& s : segs) total += s.dur;
    total += 0.05f;
    size_t N = (size_t)(total * SR);
    clip->samples.assign(N, 0.f);
    Rng rng(v.seed ^ hashString(req.text));

    // Phrase timing for declination.
    std::vector<float> phraseStart, phraseLen;
    {
        float t = 0; int cur = -1;
        for (auto& s : segs) {
            if (s.phrase != cur) { phraseStart.push_back(t); phraseLen.push_back(0); cur = s.phrase; }
            phraseLen.back() += s.dur; t += s.dur;
        }
    }
    bool whisper = req.style == SpeechStyle::Whisper;
    float styleRange = req.style == SpeechStyle::Excited ? 1.5f : req.style == SpeechStyle::Angry ? 1.3f : req.style == SpeechStyle::Sad ? 0.6f : req.style == SpeechStyle::Happy ? 1.25f : req.style == SpeechStyle::Calm ? 0.8f : 1.f;
    float stylePitch = req.style == SpeechStyle::Excited ? 1.12f : req.style == SpeechStyle::Happy ? 1.06f : req.style == SpeechStyle::Sad ? 0.94f : req.style == SpeechStyle::Angry ? 1.05f : 1.f;
    float fs = v.formantScale;

    Resonator R1, R2, R3, R4, R5, RF, RN, RB;
    float f1 = 500, f2 = 1500, f3 = 2500, av = 0, af = 0, ah = 0, fricF = 5000, fricBW = 2000, burst = 0, burstF = 2000;
    float phase = 0, periodF0 = v.pitchHz, periodAmp = 1, glotPrev = 0, tilt = 0;
    float tiltCoef = 0.15f + 0.6f * (1.f - saturate(v.brightness));
    const int FRAME = 110; // 5 ms
    size_t pos = 0;
    float tcur = 0;
    float vibPhase = 0;
    for (size_t si = 0; si < segs.size(); si++) {
        const Seg& s = segs[si];
        const Phone& p = *s.ph;
        size_t segSamples = (size_t)(s.dur * SR);
        const Phone* next = nullptr;
        for (size_t k = si + 1; k < segs.size(); k++) if (segs[k].ph->type != PP) { next = segs[k].ph; break; }
        // Viseme key at segment midpoint
        if (p.type != PP || s.dur > 0.05f) clip->visemes.push_back({tcur + s.dur * 0.5f, p.type == PP ? 0.f : p.open, p.round});
        for (size_t off = 0; off < segSamples; off += FRAME) {
            float u = segSamples ? float(off) / segSamples : 0;
            // Targets
            float t1 = p.f1, t2 = p.f2, t3 = p.f3;
            if (p.type == PD) { float k = smoothstep(0.2f, 0.95f, u); t1 = lerpf(p.f1, p.g1, k); t2 = lerpf(p.f2, p.g2, k); t3 = lerpf(p.f3, p.g3, k); }
            if (p.type == PH_ || p.type == PP) { if (next) { t1 = next->f1; t2 = next->f2; t3 = next->f3; } }
            if (p.type == PV || p.type == PD) { t1 += v.f1Shift; t2 += v.f2Shift; }
            t1 *= fs; t2 *= fs; t3 *= fs;
            float tav = 0, taf = 0, tah = 0; float tburst = 0;
            switch (p.type) {
                case PV: case PD: tav = s.stressed ? 1.0f : 0.85f; break;
                case PA: tav = 0.7f; break;
                case PN: tav = 0.55f; break;
                case PF: tav = p.voiced ? 0.45f : 0.f; taf = p.fricAmp; fricF = p.fricF * std::sqrt(fs); fricBW = p.fricBW; break;
                case PH_: tah = 0.5f; break;
                case PS:
                    if (!s.release) { tav = p.voiced ? 0.12f : 0.f; }
                    else {
                        if (u < 0.35f) { tburst = 0.9f; burstF = p.burstF * fs; }
                        if (p.fricAmp > 0) { taf = p.fricAmp; fricF = p.fricF; fricBW = p.fricBW; }
                        if (!p.voiced) tah = 0.4f * (1 - u); else tav = 0.6f * u;
                        if (next) { t1 = lerpf(t1, next->f1 * fs, u); t2 = lerpf(t2, next->f2 * fs, u); t3 = lerpf(t3, next->f3 * fs, u); }
                    }
                    break;
                case PP: break;
            }
            if (whisper) { tah = std::max(tah, tav * 0.55f); tav = 0; taf *= 0.8f; }
            // Smooth parameter tracks (coarticulation)
            float kF = (p.type == PS) ? 0.55f : 0.28f, kA = 0.45f;
            f1 += (t1 - f1) * kF; f2 += (t2 - f2) * kF; f3 += (t3 - f3) * kF;
            av += (tav - av) * kA; af += (taf - af) * kA; ah += (tah - ah) * kA; burst = tburst;
            float nasal = p.type == PN ? 1.f : v.nasality * 0.3f;
            R1.set(f1, 60 + 40 * nasal, SR); R2.set(f2, 90, SR); R3.set(f3, 150, SR);
            R4.set(3500 * fs, 250, SR); R5.set(4500 * fs, 300, SR);
            RF.set(std::min(fricF, SR * 0.45f), fricBW, SR);
            RB.set(std::min(burstF, SR * 0.45f), 1200, SR);
            RN.set(260, 100, SR);
            float fricNorm = 0.22f / std::max(1e-3f, RF.gainAt(std::min(fricF, SR * 0.45f), SR));
            float burstNorm = 0.18f / std::max(1e-3f, RB.gainAt(std::min(burstF, SR * 0.45f), SR));
            // Pitch for this frame
            float tt = (pos + off) / SR;
            int ph = s.phrase;
            float pr = (ph < (int)phraseStart.size() && phraseLen[ph] > 0) ? clampf((tt - phraseStart[ph]) / phraseLen[ph], 0, 1) : 0.5f;
            char end = ph < (int)phraseEnds.size() ? phraseEnds[ph] : '.';
            float range = v.pitchRange * styleRange;
            float decl = 1.f + 0.10f * range * (1 - pr) - 0.08f * range * pr;
            if (end == '?' && pr > 0.75f) decl += (pr - 0.75f) * 1.2f * range;
            if ((end == '.' || end == '!') && pr > 0.8f) decl -= (pr - 0.8f) * 0.6f * range;
            float accent = s.accent ? 1.f + 0.12f * v.emphasis * range * std::sin(PI * u) : 1.f;
            vibPhase += 2 * PI * 5.5f * FRAME / SR;
            float vib = 1.f + v.vibrato * 0.03f * std::sin(vibPhase);
            float f0 = v.pitchHz * stylePitch * decl * accent * vib;
            bool creakNow = v.creak > 0 && (end == '.' && pr > 0.85f);
            size_t frameEnd = std::min(segSamples, off + FRAME);
            for (size_t k = off; k < frameEnd; k++) {
                size_t idx = pos + k;
                if (idx >= N) break;
                phase += periodF0 / SR;
                if (phase >= 1.f) {
                    phase -= 1.f;
                    periodF0 = f0 * (1.f + rng.normal(0, v.jitter + (creakNow ? v.creak * 0.08f : 0)));
                    if (creakNow) periodF0 *= 0.6f;
                    periodAmp = 1.f + rng.normal(0, v.shimmer);
                }
                // Rosenberg glottal flow, differentiated.
                float oq = 0.62f, tp = oq * 0.68f, g;
                if (phase < tp) g = 0.5f * (1 - std::cos(PI * phase / tp));
                else if (phase < oq) g = std::cos(PI * 0.5f * (phase - tp) / (oq - tp));
                else g = 0;
                float dg = (g - glotPrev) * 8.f; glotPrev = g;
                float noise = rng.uniform() * 2 - 1;
                float voicing = dg * av * periodAmp;
                float breath = noise * (ah + av * v.breathiness * 0.35f * (phase < oq ? 1.f : 0.3f));
                float src = voicing + breath * 0.6f;
                tilt = tilt + (src - tilt) * (1 - tiltCoef);
                float x = tilt;
                float y = R5.tick(R4.tick(R3.tick(R2.tick(R1.tick(x)))));
                if (p.type == PN) y = y * 0.35f + RN.tick(x) * 0.9f;
                float fric = RF.tick(noise) * af * fricNorm;
                float b = RB.tick(noise) * burst * burstNorm;
                clip->samples[idx] = y * 0.9f + fric + b;
            }
        }
        pos += segSamples;
        tcur += s.dur;
    }
    // Normalise and apply short fade in/out.
    float peak = 1e-4f;
    for (float s : clip->samples) peak = std::max(peak, std::fabs(s));
    float g = (whisper ? 0.4f : 0.75f) / peak;
    for (size_t i = 0; i < clip->samples.size(); i++) {
        float fade = std::min(1.f, std::min(i, clip->samples.size() - 1 - i) / 200.f);
        clip->samples[i] *= g * fade;
    }
    clip->visemes.push_back({total, 0, 0});
    return clip;
}

} // namespace zmf
