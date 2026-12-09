// WorldFamilyTree RTV - live feed production: virtual cameras, automatic director,
// broadcast graphics. Every frame is rendered from the current simulation state;
// nothing is prerecorded and every feed is labelled with its real sim timestamp.
#pragma once
#include "sim/World.h"
#include "render/SoftwareRenderer.h"
#include <mutex>

namespace zmf {

struct LiveCamera {
    int number = 0;
    std::string name, room;
    Vec3 pos, target;
    float fov = 62.f;
    bool ptz = true;
    float pan = 0, tilt = 0, zoom = 1;   // operator offsets (radians, radians, x)
    int follow = -1;                     // houseguest being tracked (-1 = fixed framing)
    bool autoTrack = true;               // aim at the most interesting occupant
};

enum class ViewMode { Camera, Free, FirstPerson };

struct DirectorState {
    int programCamera = 16;      // the camera on "air" (16 = director select)
    int directorPick = 1;        // what the director currently selects for camera 16
    int focus = -1;              // houseguest the director is following
    std::string reason;
    double lastSwitch = -1e9;
    bool autoAudio = true;       // audio follows the program camera's room
};

class Broadcast {
public:
    explicit Broadcast(World& w);
    void initCameras();
    std::vector<LiveCamera> cams;
    DirectorState director;
    ViewMode viewMode = ViewMode::Camera;
    Vec3 freePos{18, 1.7f, 18}; float freeYaw = PI, freePitch = -0.1f;
    int firstPersonOf = -1;
    bool spoilerFree = false;
    bool captions = true;
    float timeScale = 1;             // shown on screen when != 1 (ACCELERATED label)
    bool paused = false;

    LiveCamera* camera(int number);
    // Director: choose what camera 16 shows (call ~1 Hz with the world locked).
    void updateDirector();
    // Build the camera view for a camera number (world locked).
    CameraView viewFor(int number);
    CameraView programView();
    int effectiveCamera() const { return director.programCamera == 16 ? director.directorPick : director.programCamera; }
    std::string roomForCamera(int number) const;
    ListenTarget programListen(const ListenTarget& operatorChoice);
    int occupancy(const std::string& room) const;
    int maxLayerFor(const CameraView& v) const;

    // Render a full broadcast frame (3D + graphics). Locks are the caller's job:
    // buildScene() needs the world lock, renderFrame() does not.
    struct Snapshot {
        RenderScene scene; CameraView view; int camera = 0; std::string camName, roomName;
        std::string clock, phase, status; std::vector<std::string> captionLines; std::vector<std::string> board;
        Json comp; bool live = true; float timeScale = 1; bool paused = false; int maxLayer = 99; std::string viewLabel;
    };
    void buildSnapshot(Snapshot& s, int cameraNumber, int lodBias, bool withMicLive = true);
    void renderFrame(SoftwareRenderer& r, const Snapshot& s, Image& out, bool graphics = true);
    static void drawGraphics(Canvas& c, const Snapshot& s);

private:
    World& w_;
};

} // namespace zmf
