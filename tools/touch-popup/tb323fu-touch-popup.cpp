// SPDX-License-Identifier: MIT
// Pure wl_touch routing plugin for TB323FU on Hyprland 0.57.2.
//
// Hyprland's CInputManager::onTouchDown() unconditionally calls refocus(),
// emitting wl_keyboard::leave/enter and synthetic wl_pointer motion before
// wl_touch::down reaches clients. Chromium Aura dismisses touch text selection
// handles and the floating Copy menu on pointer motion or keyboard-focus churn.
//
// Loaded AFTER hyprgrass.so, this plugin intercepts single/multi-touch events
// targeting the already-focused Wayland window or its popups (skipping top/overlay
// layers, locked sessions, X11 windows, unfocused windows, and grab-rejected taps)
// and delivers pure wl_touch events directly through CSeatManager.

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
CHyprSignalListener g_downListener;
CHyprSignalListener g_motionListener;
CHyprSignalListener g_upListener;
CHyprSignalListener g_cancelListener;

struct STouchSlot {
    PHLMONITORREF mon;
    WP<CWLSurfaceResource> surf;
    WP<Desktop::View::CPopup> popup;
    Vector2D origin;
};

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

void onTouchDown(ITouch::SDownEvent e, Event::SCallbackInfo& info) {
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

    // 1) Focused window popups first (touch selection Copy menu, dropdowns, menus).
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
        g_slots[e.touchID] = STouchSlot{mon, surf, popup, origin};
        g_pInputManager->m_lastInputTouch = true;
        g_pSeatManager->sendTouchDown(surf, e.timeMs, e.touchID, local);
        info.cancelled = true;
        return;
    }

    // 2) Already-focused Wayland window surface (handles, text selection, scrolling).
    auto hitWin = hit.windowAt(pos, Desktop::View::FOCUS_PRIORITY);
    if (!hitWin) {
        hitWin = hit.windowAt(pos, Desktop::View::ALLOW_FLOATING | Desktop::View::RESERVED_EXTENTS | Desktop::View::INPUT_EXTENTS);
    }
    if (hitWin != focusedWin) return;

    Vector2D local;
    const auto surf = hit.windowSurfaceAt(pos, focusedWin, local);
    if (!surf) return;
    if (g_pSeatManager->m_seatGrab && !g_pSeatManager->m_seatGrab->accepts(surf)) {
        return;
    }

    g_slots[e.touchID] = STouchSlot{mon, surf, {}, pos - local};
    g_pInputManager->m_lastInputTouch = true;
    g_pSeatManager->sendTouchDown(surf, e.timeMs, e.touchID, local);
    info.cancelled = true;
}

void onTouchMotion(ITouch::SMotionEvent e, Event::SCallbackInfo& info) {
    auto it = g_slots.find(e.touchID);
    if (it == g_slots.end()) return;
    if (info.cancelled) {
        g_slots.erase(it);
        return;
    }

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

void onTouchUp(ITouch::SUpEvent e, Event::SCallbackInfo& info) {
    auto it = g_slots.find(e.touchID);
    if (it == g_slots.end()) return;
    g_slots.erase(it);
    if (!g_pSeatManager || !g_pInputManager) return;

    g_pInputManager->m_lastInputTouch = true;
    g_pSeatManager->sendTouchUp(e.timeMs, e.touchID);
    info.cancelled = true;
}

void onTouchCancel(ITouch::SCancelEvent, Event::SCallbackInfo& info) {
    if (g_slots.empty()) return;
    g_slots.clear();
    if (!g_pSeatManager) return;

    g_pSeatManager->sendTouchCancel();
    info.cancelled = true;
}

} // namespace

APICALL EXPORT std::string PLUGIN_API_VERSION() {
    return HYPRLAND_API_VERSION;
}

APICALL EXPORT PLUGIN_DESCRIPTION_INFO PLUGIN_INIT(HANDLE handle) {
    g_handle = handle;
    g_downListener = Event::bus()->m_events.input.touch.down.listen(onTouchDown);
    g_motionListener = Event::bus()->m_events.input.touch.motion.listen(onTouchMotion);
    g_upListener = Event::bus()->m_events.input.touch.up.listen(onTouchUp);
    g_cancelListener = Event::bus()->m_events.input.touch.cancel.listen(onTouchCancel);
    return {
        "tb323fu-touch-popup",
        "Pure wl_touch delivery for focused Wayland windows and popups",
        "omarchy-y700-gen5",
        "0.1.0",
    };
}

APICALL EXPORT void PLUGIN_EXIT() {
    g_downListener.reset();
    g_motionListener.reset();
    g_upListener.reset();
    g_cancelListener.reset();
    g_slots.clear();
}
