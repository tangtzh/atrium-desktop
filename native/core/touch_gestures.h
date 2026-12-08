// Touch gestures for the bar's pointer input window. Pure logic: the window
// procedure only supplies client points and a monotonic clock, so the detector
// can be unit-tested without a touch device.
#pragma once

#include <windows.h>

#include <cstdint>
#include <cstdlib>

namespace atrium {

enum class TouchGesture { None, Tap, SwipeUp, SwipeDown, SwipeLeft, SwipeRight };

class TouchGestureDetector {
public:
    // A second finger while one is tracked is ignored: the first finger owns the gesture.
    void Down(uint32_t id, POINT pt, ULONGLONG tick)
    {
        if (active_ && id_ != id)
            return;
        active_ = true;
        id_ = id;
        start_ = pt;
        last_ = pt;
        startTick_ = tick;
        lastTick_ = tick;
    }

    void Move(uint32_t id, POINT pt, ULONGLONG tick)
    {
        if (!active_ || id_ != id)
            return;
        last_ = pt;
        lastTick_ = tick;
    }

    TouchGesture Up(uint32_t id, POINT pt, ULONGLONG tick)
    {
        if (!active_ || id_ != id)
            return TouchGesture::None;
        active_ = false;
        const int dx = pt.x - start_.x, dy = pt.y - start_.y;
        if (tick - startTick_ > kMaxGestureMs || tick < startTick_)
            return TouchGesture::None;
        const int ax = std::abs(dx), ay = std::abs(dy);
        // A diagonal drag is not a gesture: it is an ordinary drag of an icon.
        if (ay >= kAxisPx && ay > ax * 4 / 3)
            return dy < 0 ? TouchGesture::SwipeUp : TouchGesture::SwipeDown;
        if (ax >= kAxisPx && ax > ay * 4 / 3)
            return dx < 0 ? TouchGesture::SwipeLeft : TouchGesture::SwipeRight;
        if (ax <= kTapSlopPx && ay <= kTapSlopPx)
            return TouchGesture::Tap;
        return TouchGesture::None;
    }

    void Cancel() { active_ = false; }
    bool Active() const { return active_; }
    uint32_t Id() const { return id_; }
    POINT Last() const { return last_; }
    ULONGLONG LastTick() const { return lastTick_; }

    static constexpr ULONGLONG kMaxGestureMs = 800;
    static constexpr int kAxisPx = 56;
    static constexpr int kTapSlopPx = 12;

private:
    bool active_ = false;
    uint32_t id_ = 0;
    POINT start_{};
    POINT last_{};
    ULONGLONG startTick_ = 0;
    ULONGLONG lastTick_ = 0;
};

} // namespace atrium
