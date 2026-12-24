// SPDX-License-Identifier: MIT
// Pure wl_touch routing plugin for TB323FU on Hyprland 0.57.2.
//
// Two interactions with hyprgrass.so broke Chromium Aura's touch selection
// handles and floating WaylandBubble Copy menu:
//   1. hyprgrass registers its touch hooks inside function-local statics with
//      an empty pluginExit(), so its GestureManager::onTouchDown() stays ahead
//      of later listeners and unconditionally calls refocus(pos), emitting
//      synthetic wl_pointer motion before wl_touch::down arrives. Chromium's
//      EnvEventObserver reacts to kMouseMoved by dismissing handles and menus.
//      We cancel input.mouse.move whenever m_lastInputTouch is true (and not
//      tablet/drag/dnd) and the target is the focused Wayland window or its
//      popups/subsurfaces — completely independent of plugin load order.
//   2. hyprgrass's GestureManager::onTouchUp() reads
//      g_pInputManager->m_touchData.touchFocusSurface. Cancelling Hyprland's
//      onTouchDown() without populating m_touchData left it null, making
//      hyprgrass unconditionally return SEND_CANCEL (info.cancelled = true) on
//      every finger lift so our plugin sent wl_touch::cancel instead of
//      wl_touch::up. We populate m_touchData with the persistent root surface
//      on touch down so hyprgrass returns 0 for normal taps and drags.

#ifndef WLR_USE_UNSTABLE
#define WLR_USE_UNSTABLE
#endif

#include <cstdarg>
#include <cstdint>
#include <cstdio>
#include <ctime>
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
#include <hyprland/src/layout/LayoutManager.hpp>
#include <hyprland/src/layout/supplementary/DragController.hpp>
#include <hyprland/src/managers/SeatManager.hpp>
#include <hyprland/src/managers/SessionLockManager.hpp>
#include <hyprland/src/managers/input/InputManager.hpp>
#include <hyprland/src/output/Monitor.hpp>
#include <hyprland/src/plugins/PluginAPI.hpp>
#include <hyprland/src/protocols/core/Compositor.hpp>
#include <hyprland/src/protocols/core/DataDevice.hpp>
#include <hyprland/src/protocols/core/Subcompositor.hpp>
#include <hyprland/src/state/MonitorState.hpp>

namespace {

constexpr const char* kDebugLogPath = "/tmp/tb323fu-touch-debug.log";

HANDLE g_handle = nullptr;
CHyprSignalListener g_mouseMoveListener;
CHyprSignalListener g_downListener;
CHyprSignalListener g_motionListener;
CHyprSignalListener g_upListener;
CHyprSignalListener g_cancelListener;

struct STouchSlot {
    PHLMONITORREF mon;
    WP<CWLSurfaceResource> surf;
    WP<Desktop::View::CPopup> popup;
    Vector2D origin;
    uint32_t motionCount = 0;
};

struct STouchTarget {
    bool valid = false;
    PHLWINDOW win;
    SP<CWLSurfaceResource> surf;
    SP<Desktop::View::CPopup> popup;
    Vector2D origin;
    Vector2D local;
};

bool g_debug = false;
std::unordered_map<int32_t, STouchSlot> g_slots;

void dbgLog(const char* fmt, ...) {
    FILE* fp = fopen(kDebugLogPath, "a");
    if (!fp) return;
    struct timespec ts {};
    clock_gettime(CLOCK_MONOTONIC, &ts);
    fprintf(fp, "[%ld.%03ld] ", static_cast<long>(ts.tv_sec), ts.tv_nsec / 1000000L);
    va_list ap;
    va_start(ap, fmt);
    vfprintf(fp, fmt, ap);
    va_end(ap);
    fputc('\n', fp);
    fclose(fp);
}

uint32_t surfId(const SP<CWLSurfaceResource>& s) {
    return s ? s->id() : 0;
}

uint32_t ptrFocusId() {
    return g_pSeatManager ? surfId(g_pSeatManager->m_state.pointerFocus.lock()) : 0;
}

uint32_t touchFocusId() {
    return g_pSeatManager ? surfId(g_pSeatManager->m_state.touchFocus.lock()) : 0;
}

uint32_t kbFocusId() {
    return g_pSeatManager ? surfId(g_pSeatManager->m_state.keyboardFocus.lock()) : 0;
}

void dumpWindowTree(const PHLWINDOW& win, const char* tag) {
    if (!win) {
        dbgLog("DUMP[%s]: win=null ptr=%u touch=%u kb=%u", tag, ptrFocusId(), touchFocusId(), kbFocusId());
        return;
    }
    const Vector2D goal = win->position(Desktop::View::IGeometric::GEOMETRIC_GOAL);
    const CBox lb = win->layoutBox();
    dbgLog("DUMP[%s]: win=%p isX11=%d goal=(%.1f,%.1f) layout=(%.1f,%.1f,%.1fx%.1f) ptr=%u touch=%u kb=%u",
           tag, static_cast<void*>(win.get()), win->backend().isX11() ? 1 : 0,
           goal.x, goal.y, lb.x, lb.y, lb.w, lb.h,
           ptrFocusId(), touchFocusId(), kbFocusId());

    if (win->wlSurface() && win->wlSurface()->resource()) {
        win->wlSurface()->resource()->breadthfirst(
            [](SP<CWLSurfaceResource> surf, const Vector2D& offset, void*) {
                if (!surf) return;
                auto eff = surf->m_current.effectiveInputRegion();
                auto eb = eff.getExtents();
                const int role = surf->m_role ? static_cast<int>(surf->m_role->role()) : -1;
                dbgLog("  SURF id=%u mapped=%d role=%d off=(%.1f,%.1f) size=(%.1f,%.1f) inputInf=%d effBox=(%.1f,%.1f,%.1fx%.1f) subs=%zu",
                       surf->id(), surf->m_mapped ? 1 : 0, role,
                       offset.x, offset.y, surf->m_current.size.x, surf->m_current.size.y,
                       surf->m_current.inputIsInfinite ? 1 : 0,
                       eb.x, eb.y, eb.w, eb.h, surf->m_subsurfaces.size());
            },
            nullptr);
    }

    if (const auto head = win->popupHead()) {
        dbgLog("  POPUPS: total=%zu mapped=%zu", head->allChildrenCount(), head->allMappedChildrenCount());
        head->breadthfirst(
            [](SP<Desktop::View::CPopup> p, void*) {
                if (!p) return;
                const auto pRes = p->wlSurface() ? p->wlSurface()->resource() : nullptr;
                const Vector2D cg = p->coordsGlobal();
                const Vector2D sz = p->size();
                dbgLog("    POPUP id=%u coordsGlobal=(%.1f,%.1f) size=(%.1f,%.1f) inert=%d",
                       surfId(pRes), cg.x, cg.y, sz.x, sz.y, p->inert() ? 1 : 0);
            },
            nullptr);
    }
}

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

PHLMONITOR findMonitorAtPos(const Vector2D& pos) {
    if (State::monitorState()) {
        if (const auto mon = State::monitorState()->query().vec(pos).run()) {
            return mon;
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

STouchTarget resolveFocusedTarget(const PHLMONITOR& mon, const Vector2D& pos, bool allowSubpixelFallback) {
    if (!g_pSeatManager || !g_pInputManager || !Desktop::viewState() || !Desktop::focusState() || !mon) {
        return {};
    }
    if (g_pInputManager->getClickMode() != CLICKMODE_DEFAULT) {
        return {};
    }
    if (g_pSessionLockManager && g_pSessionLockManager->isSessionLocked()) {
        return {};
    }
    if (g_layoutManager && g_layoutManager->dragController() && g_layoutManager->dragController()->target()) {
        return {};
    }
    if (PROTO::data && PROTO::data->dndActive()) {
        return {};
    }

    const auto hit = Desktop::viewState()->hitTest();
    if (hitsTopOrOverlayLayer(hit, mon, pos)) {
        return {};
    }

    const auto focusedWin = Desktop::focusState()->window();
    if (!focusedWin || focusedWin->backend().isX11()) {
        return {};
    }

    // 1) Focused window xdg_popups first (dropdowns, menus).
    const auto head = focusedWin->popupHead();
    auto popup = head ? head->at(pos, true) : nullptr;
    if (!popup && head) {
        popup = head->at(pos, false);
    }
    if (popup && popup->wlSurface() && popup->wlSurface()->resource()) {
        const auto surf = popup->wlSurface()->resource();
        if (g_pSeatManager->m_seatGrab && !g_pSeatManager->m_seatGrab->accepts(surf)) {
            return {};
        }
        const Vector2D origin = popup->coordsGlobal();
        return STouchTarget{true, focusedWin, surf, popup, origin, pos - origin};
    }

    // 2) Already-focused Wayland window surface and wl_subsurfaces (including
    //    Chrome's WaylandBubble Copy menu, even when overhanging the window box).
    auto hitWin = hit.windowAt(pos, Desktop::View::FOCUS_PRIORITY);
    if (!hitWin) {
        hitWin = hit.windowAt(pos, Desktop::View::ALLOW_FLOATING | Desktop::View::RESERVED_EXTENTS | Desktop::View::INPUT_EXTENTS);
    }
    if (hitWin && hitWin != focusedWin) {
        return {};
    }

    Vector2D local;
    Vector2D probe = pos;
    auto surf = hit.windowSurfaceAt(probe, focusedWin, local);
    if (!surf && allowSubpixelFallback) {
        probe = pos + Vector2D{0.5, 0.5};
        surf = hit.windowSurfaceAt(probe, focusedWin, local);
    }
    if (!surf) {
        return {};
    }
    if (!hitWin && focusedWin->wlSurface() && surf == focusedWin->wlSurface()->resource()) {
        return {};
    }
    if (g_pSeatManager->m_seatGrab && !g_pSeatManager->m_seatGrab->accepts(surf)) {
        return {};
    }

    return STouchTarget{true, focusedWin, surf, nullptr, probe - local, local};
}

void cancelActiveSlots() {
    if (g_slots.empty()) return;
    g_slots.clear();
    if (g_pSeatManager) {
        g_pSeatManager->sendTouchCancel();
    }
}

void onMouseMove(Vector2D pos, Event::SCallbackInfo& info) {
    if (info.cancelled || !g_pInputManager) return;
    if (!g_pInputManager->m_lastInputTouch || g_pInputManager->m_lastInputTablet) {
        if (g_debug) {
            dbgLog("MOUSE_MOVE pass pos=(%.1f,%.1f) lastTouch=%d lastTablet=%d ptr=%u",
                   pos.x, pos.y, g_pInputManager->m_lastInputTouch ? 1 : 0,
                   g_pInputManager->m_lastInputTablet ? 1 : 0, ptrFocusId());
        }
        return;
    }

    const auto mon = findMonitorAtPos(pos);
    const auto target = resolveFocusedTarget(mon, pos, /*allowSubpixelFallback=*/true);
    if (target.valid) {
        info.cancelled = true;
    }
    if (g_debug) {
        dbgLog("MOUSE_MOVE pos=(%.1f,%.1f) lastTouch=1 cancel=%d surf=%u ptr=%u",
               pos.x, pos.y, info.cancelled ? 1 : 0, surfId(target.surf), ptrFocusId());
    }
}

void onTouchDown(ITouch::SDownEvent e, Event::SCallbackInfo& info) {
    if (info.cancelled) {
        if (g_debug) dbgLog("DOWN id=%d CANCELLED_BY_HG activeSlots=%zu", e.touchID, g_slots.size());
        cancelActiveSlots();
        return;
    }

    const auto mon = findMonitor(e);
    if (!mon) return;
    const Vector2D pos = mon->m_position + (e.pos * mon->m_size);
    const auto target = resolveFocusedTarget(mon, pos, /*allowSubpixelFallback=*/false);
    if (!target.valid) {
        if (g_debug) dbgLog("DOWN id=%d pos=(%.1f,%.1f) passthrough", e.touchID, pos.x, pos.y);
        return;
    }

    // Keep g_pInputManager->m_touchData populated with the persistent root
    // surface so hyprgrass's GestureManager::onTouchUp() finds a valid client
    // instead of unconditionally returning SEND_CANCEL on finger lift.
    const auto persistentSurf = (target.win->wlSurface() && target.win->wlSurface()->resource())
                                    ? target.win->wlSurface()->resource()
                                    : target.surf;
    g_pInputManager->m_touchData.touchFocusLockSurface.reset();
    g_pInputManager->m_touchData.touchFocusLS.reset();
    g_pInputManager->m_touchData.touchFocusWindow = target.win;
    g_pInputManager->m_touchData.touchFocusSurface = persistentSurf;
    g_pInputManager->m_touchData.touchSurfaceOrigin = target.origin;
    g_pInputManager->m_touchData.lastTouchPos = pos;

    g_slots[e.touchID] = STouchSlot{mon, target.surf, target.popup, target.origin, 0};
    g_pInputManager->m_lastInputTouch = true;
    g_pSeatManager->sendTouchDown(target.surf, e.timeMs, e.touchID, target.local);
    info.cancelled = true;
    if (g_debug) {
        dbgLog("DOWN id=%d SENT surf=%u isPopup=%d origin=(%.1f,%.1f) local=(%.1f,%.1f) ptr=%u touch=%u",
               e.touchID, surfId(target.surf), target.popup ? 1 : 0,
               target.origin.x, target.origin.y, target.local.x, target.local.y,
               ptrFocusId(), touchFocusId());
    }
}

void onTouchMotion(ITouch::SMotionEvent e, Event::SCallbackInfo& info) {
    if (info.cancelled) {
        if (g_debug) dbgLog("MOTION id=%d CANCELLED_BY_HG activeSlots=%zu", e.touchID, g_slots.size());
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
    g_pInputManager->m_touchData.lastTouchPos = pos;

    if (g_debug && it->second.motionCount < 3) {
        dbgLog("MOTION id=%d n=%u local=(%.1f,%.1f) surf=%u",
               e.touchID, it->second.motionCount, local.x, local.y, surfId(it->second.surf.lock()));
    }
    it->second.motionCount++;

    g_pInputManager->m_lastInputTouch = true;
    g_pSeatManager->sendTouchMotion(e.timeMs, e.touchID, local);
    info.cancelled = true;
}

void onTouchUp(ITouch::SUpEvent e, Event::SCallbackInfo& info) {
    if (info.cancelled) {
        if (g_debug) dbgLog("UP id=%d CANCELLED_BY_HG activeSlots=%zu", e.touchID, g_slots.size());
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
    if (g_debug) {
        dbgLog("UP id=%d SENT sendTouchUp ptr=%u touch=%u", e.touchID, ptrFocusId(), touchFocusId());
    }
}

void onTouchCancel(ITouch::SCancelEvent, Event::SCallbackInfo& info) {
    if (g_debug) {
        dbgLog("CANCEL inCancel=%d activeSlots=%zu", info.cancelled ? 1 : 0, g_slots.size());
    }
    if (g_slots.empty()) return;
    g_slots.clear();
    if (!g_pSeatManager) return;

    g_pSeatManager->sendTouchCancel();
    info.cancelled = true;
}

void armPostListeners() {
    g_downListener.reset();
    g_motionListener.reset();
    g_upListener.reset();
    g_cancelListener.reset();

    g_downListener = Event::bus()->m_events.input.touch.down.listen(onTouchDown);
    g_motionListener = Event::bus()->m_events.input.touch.motion.listen(onTouchMotion);
    g_upListener = Event::bus()->m_events.input.touch.up.listen(onTouchUp);
    g_cancelListener = Event::bus()->m_events.input.touch.cancel.listen(onTouchCancel);
}

int luaArmPost(lua_State*) {
    armPostListeners();
    return 0;
}

int luaDebugOn(lua_State*) {
    g_debug = true;
    dbgLog("DEBUG enabled");
    return 0;
}

int luaDebugOff(lua_State*) {
    g_debug = false;
    return 0;
}

int luaDumpFocused(lua_State*) {
    const auto win = Desktop::focusState() ? Desktop::focusState()->window() : nullptr;
    dumpWindowTree(win, "manual");
    return 0;
}

} // namespace

APICALL EXPORT std::string PLUGIN_API_VERSION() {
    return HYPRLAND_API_VERSION;
}

APICALL EXPORT PLUGIN_DESCRIPTION_INFO PLUGIN_INIT(HANDLE handle) {
    g_handle = handle;
    g_mouseMoveListener = Event::bus()->m_events.input.mouse.move.listen(onMouseMove);
    armPostListeners();
    HyprlandAPI::addLuaFunction(g_handle, "tb323fu_touch_popup", "arm_post", luaArmPost);
    HyprlandAPI::addLuaFunction(g_handle, "tb323fu_touch_popup", "debug_on", luaDebugOn);
    HyprlandAPI::addLuaFunction(g_handle, "tb323fu_touch_popup", "debug_off", luaDebugOff);
    HyprlandAPI::addLuaFunction(g_handle, "tb323fu_touch_popup", "dump_focused", luaDumpFocused);
    return {
        "tb323fu-touch-popup",
        "Pure wl_touch delivery for focused Wayland windows and popups",
        "omarchy-y700-gen5",
        "0.3.0",
    };
}

APICALL EXPORT void PLUGIN_EXIT() {
    g_mouseMoveListener.reset();
    g_downListener.reset();
    g_motionListener.reset();
    g_upListener.reset();
    g_cancelListener.reset();
    g_debug = false;
    g_slots.clear();
}
