// SPDX-License-Identifier: MIT
// Pure wl_touch routing plugin for TB323FU on Hyprland 0.57.2.
//
// Both Hyprland's CInputManager::onTouchDown() and hyprgrass's
// GestureManager::onTouchDown() unconditionally call refocus(pos), emitting
// synthetic wl_pointer motion before wl_touch::down reaches clients.
// Chromium Aura's TouchSelectionControllerClientAura::EnvEventObserver
// observes kMouseMoved globally and immediately calls
// HideAndDisallowShowingAutomatically(), destroying both teardrop selection
// handles and the floating Copy menu before the touch ever arrives.
//
// This plugin sandwiches hyprgrass on Event::bus()->m_events.input.touch.down:
//   1. Loaded BEFORE hyprgrass.so: a PRE touch.down listener checks whether the
//      touch targets the already-focused Wayland window or its popups/
//      subsurfaces (skipping top/overlay layers, locked sessions, X11 windows,
//      unfocused windows, empty gaps, and grab-rejected taps). When matched, it
//      sets g_suppressMouseMove = true so the input.mouse.move listener cancels
//      hyprgrass's refocus() pointer synthesis while leaving touch.down
//      uncancelled for edge swipes and multi-finger gestures.
//   2. After hyprgrass loads, hypr-tablet.lua calls
//      hl.plugin.tb323fu_touch_popup.arm_post(), re-registering the POST
//      touch.{down,motion,up,cancel} listeners behind hyprgrass. If hyprgrass
//      didn't claim the event, the POST listener delivers pure wl_touch events
//      through CSeatManager and cancels touch.down to skip Hyprland's own
//      second refocus(). If hyprgrass claims a sequence mid-flight, active
//      slots are cancelled cleanly via sendTouchCancel().

#ifndef WLR_USE_UNSTABLE
#define WLR_USE_UNSTABLE
#endif

#include <cstdint>
#include <string>
#include <unordered_map>

#include <hyprland/src/Compositor.hpp>
#include <hyprland/src/desktop/state/FocusState.hpp>
#include <hyprland/src/desktop/state/ViewHitTester.hpp>
#include <hyprland/src/desktop/state/ViewState.hpp>
#include <hyprland/src/desktop/view/LayerSurface.hpp>
#include <hyprland/src/desktop/view/Popup.hpp>
#include <hyprland/src/desktop/view/WLSurface.hpp>
#include <hyprland/src/desktop/view/window/Window.hpp>
#include <hyprland/src/desktop/view/window/WindowBackend.hpp>
#include <hyprland/src/devices/ITouch.hpp>
#include <hyprland/src/event/EventBus.hpp>
#include <hyprland/src/managers/SeatManager.hpp>
#include <hyprland/src/managers/SessionLockManager.hpp>
#include <hyprland/src/managers/input/InputManager.hpp>
#include <hyprland/src/output/Monitor.hpp>
#include <hyprland/src/plugins/PluginAPI.hpp>
#include <hyprland/src/protocols/core/Compositor.hpp>
#include <hyprland/src/state/MonitorState.hpp>

namespace {

HANDLE g_handle = nullptr;
CHyprSignalListener g_downPreListener;
CHyprSignalListener g_mouseMoveListener;
CHyprSignalListener g_downPostListener;
CHyprSignalListener g_motionPostListener;
CHyprSignalListener g_upPostListener;
CHyprSignalListener g_cancelPostListener;

struct STouchSlot {
    PHLMONITORREF mon;
    WP<CWLSurfaceResource> surf;
    WP<Desktop::View::CPopup> popup;
    Vector2D origin;
};

struct SPendingTouch {
    bool valid = false;
    int32_t touchID = 0;
    PHLMONITORREF mon;
    WP<CWLSurfaceResource> surf;
    WP<Desktop::View::CPopup> popup;
    Vector2D origin;
    Vector2D local;
};

bool g_suppressMouseMove = false;
SPendingTouch g_pending{};
std::unordered_map<int32_t, STouchSlot> g_slots;

PHLMONITOR findMonitor(const ITouch::SDownEvent& e) {
    const std::string bound = e.device ? e.device->m_boundOutput : "";
    if (!bound.empty() && State::monitorState()) {
        for (const auto& mon : State::monitorState()->monitors()) {
            if (mon && mon->m_name == bound) {
                return mon;
            }
        }
    }
    return Desktop::focusState() ? Desktop::focusState()->monitor() : nullptr;
}

bool hitsTopOrOverlayLayer(const Desktop::CViewHitTester& hit, const PHLMONITOR& mon, const Vector2D& pos) {
    Vector2D tmpCoords;
    PHLLS tmpLs;
    if (hit.layerPopupSurfaceAt(pos, mon, &tmpCoords, &tmpLs)) {
        return true;
    }
    if (hit.layerSurfaceAt(pos, &mon->m_layerSurfaceLayers[3], &tmpCoords, &tmpLs)) {
        return true;
    }
    if (hit.layerSurfaceAt(pos, &mon->m_layerSurfaceLayers[2], &tmpCoords, &tmpLs)) {
        return true;
    }
    return false;
}

void cancelActiveSlots() {
    if (g_slots.empty()) return;
    g_slots.clear();
    if (g_pSeatManager) {
        g_pSeatManager->sendTouchCancel();
    }
}

void onMouseMove(Vector2D, Event::SCallbackInfo& info) {
    if (g_suppressMouseMove) {
        info.cancelled = true;
    }
}

void onTouchDownPre(ITouch::SDownEvent e, Event::SCallbackInfo& info) {
    g_suppressMouseMove = false;
    g_pending = {};

    if (info.cancelled || !g_pSeatManager || !g_pInputManager) return;
    if (g_pInputManager->getClickMode() != CLICKMODE_DEFAULT) return;
    if (g_pSessionLockManager && g_pSessionLockManager->isSessionLocked()) return;
    if (!Desktop::viewState() || !Desktop::focusState()) return;

    const auto mon = findMonitor(e);
    if (!mon) return;

    const Vector2D pos = mon->m_position + (e.pos * mon->m_size);
    const auto hit = Desktop::viewState()->hitTest();

    if (hitsTopOrOverlayLayer(hit, mon, pos)) return;

    const auto focusedWin = Desktop::focusState()->window();
    if (!focusedWin || focusedWin->backend().isX11()) return;

    // 1) Focused window xdg_popups first (dropdowns, menus).
    const auto head = focusedWin->popupHead();
    auto popup = head ? head->at(pos, true) : nullptr;
    if (!popup && head) {
        popup = head->at(pos, false);
    }
    if (popup && popup->wlSurface() && popup->wlSurface()->resource()) {
        const auto surf = popup->wlSurface()->resource();
        if (g_pSeatManager->m_seatGrab && !g_pSeatManager->m_seatGrab->accepts(surf)) {
            return;
        }
        const Vector2D origin = popup->coordsGlobal();
        const Vector2D local = pos - origin;
        g_pending = SPendingTouch{true, e.touchID, mon, surf, popup, origin, local};
        g_suppressMouseMove = true;
        return;
    }

    // 2) Already-focused Wayland window surface and wl_subsurfaces (including
    //    Chrome's WaylandBubble Copy menu, even when overhanging the window box).
    auto hitWin = hit.windowAt(pos, Desktop::View::FOCUS_PRIORITY);
    if (!hitWin) {
        hitWin = hit.windowAt(pos, Desktop::View::ALLOW_FLOATING | Desktop::View::RESERVED_EXTENTS | Desktop::View::INPUT_EXTENTS);
    }
    if (hitWin && hitWin != focusedWin) return;

    Vector2D local;
    const auto surf = hit.windowSurfaceAt(pos, focusedWin, local);
    if (!surf) return;
    if (!hitWin && focusedWin->wlSurface() && surf == focusedWin->wlSurface()->resource()) {
        return;
    }
    if (g_pSeatManager->m_seatGrab && !g_pSeatManager->m_seatGrab->accepts(surf)) {
        return;
    }

    g_pending = SPendingTouch{true, e.touchID, mon, surf, {}, pos - local, local};
    g_suppressMouseMove = true;
}

void onTouchDownPost(ITouch::SDownEvent e, Event::SCallbackInfo& info) {
    g_suppressMouseMove = false;
    const SPendingTouch pending = g_pending;
    g_pending = {};

    if (info.cancelled) {
        cancelActiveSlots();
        return;
    }
    if (!pending.valid || pending.touchID != e.touchID) return;

    const auto mon = pending.mon.lock();
    const auto surf = pending.surf.lock();
    if (!mon || !surf || !g_pSeatManager || !g_pInputManager) return;

    g_slots[e.touchID] = STouchSlot{mon, surf, pending.popup, pending.origin};
    g_pInputManager->m_lastInputTouch = true;
    g_pSeatManager->sendTouchDown(surf, e.timeMs, e.touchID, pending.local);
    info.cancelled = true;
}

void onTouchMotionPost(ITouch::SMotionEvent e, Event::SCallbackInfo& info) {
    if (info.cancelled) {
        cancelActiveSlots();
        return;
    }

    auto it = g_slots.find(e.touchID);
    if (it == g_slots.end()) return;

    const auto mon = it->second.mon.lock();
    if (!mon || !g_pSeatManager || !g_pInputManager) {
        g_slots.erase(it);
        return;
    }

    const Vector2D pos = mon->m_position + (e.pos * mon->m_size);
    if (const auto popup = it->second.popup.lock()) {
        it->second.origin = popup->coordsGlobal();
    }
    const Vector2D local = pos - it->second.origin;

    g_pInputManager->m_lastInputTouch = true;
    g_pSeatManager->sendTouchMotion(e.timeMs, e.touchID, local);
    info.cancelled = true;
}

void onTouchUpPost(ITouch::SUpEvent e, Event::SCallbackInfo& info) {
    if (info.cancelled) {
        cancelActiveSlots();
        return;
    }

    auto it = g_slots.find(e.touchID);
    if (it == g_slots.end()) return;
    g_slots.erase(it);
    if (!g_pSeatManager || !g_pInputManager) return;

    g_pInputManager->m_lastInputTouch = true;
    g_pSeatManager->sendTouchUp(e.timeMs, e.touchID);
    info.cancelled = true;
}

void onTouchCancelPost(ITouch::SCancelEvent, Event::SCallbackInfo& info) {
    if (g_slots.empty()) return;
    g_slots.clear();
    if (!g_pSeatManager) return;

    g_pSeatManager->sendTouchCancel();
    info.cancelled = true;
}

void armPostListeners() {
    g_downPostListener.reset();
    g_motionPostListener.reset();
    g_upPostListener.reset();
    g_cancelPostListener.reset();

    g_downPostListener = Event::bus()->m_events.input.touch.down.listen(onTouchDownPost);
    g_motionPostListener = Event::bus()->m_events.input.touch.motion.listen(onTouchMotionPost);
    g_upPostListener = Event::bus()->m_events.input.touch.up.listen(onTouchUpPost);
    g_cancelPostListener = Event::bus()->m_events.input.touch.cancel.listen(onTouchCancelPost);
}

int luaArmPost(lua_State*) {
    armPostListeners();
    return 0;
}

} // namespace

APICALL EXPORT std::string PLUGIN_API_VERSION() {
    return HYPRLAND_API_VERSION;
}

APICALL EXPORT PLUGIN_DESCRIPTION_INFO PLUGIN_INIT(HANDLE handle) {
    g_handle = handle;
    g_downPreListener = Event::bus()->m_events.input.touch.down.listen(onTouchDownPre);
    g_mouseMoveListener = Event::bus()->m_events.input.mouse.move.listen(onMouseMove);
    armPostListeners();
    HyprlandAPI::addLuaFunction(g_handle, "tb323fu_touch_popup", "arm_post", luaArmPost);
    return {
        "tb323fu-touch-popup",
        "Pure wl_touch delivery for focused Wayland windows and popups",
        "omarchy-y700-gen5",
        "0.2.0",
    };
}

APICALL EXPORT void PLUGIN_EXIT() {
    g_downPreListener.reset();
    g_mouseMoveListener.reset();
    g_downPostListener.reset();
    g_motionPostListener.reset();
    g_upPostListener.reset();
    g_cancelPostListener.reset();
    g_suppressMouseMove = false;
    g_pending = {};
    g_slots.clear();
}
