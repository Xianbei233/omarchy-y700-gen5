// SPDX-License-Identifier: MIT
// Native 120 FPS hold-last-frame rotation animation plugin for TB323FU on Hyprland 0.57.2.
//
// Enqueues a custom EK_CUSTOM pass element at RENDER_LAST_MOMENT so it executes at the
// END of CRenderPass::render() on top of every window and layer surface (avoiding
// pre-pass overwrites), crossfading smoothly from a full-res snapshot with Android curves.

#ifndef WLR_USE_UNSTABLE
#define WLR_USE_UNSTABLE
#endif

#include <GLES3/gl3.h>

#include <algorithm>
#include <chrono>
#include <cmath>
#include <cstdint>
#include <fstream>
#include <string>
#include <vector>

#include <hyprland/src/Compositor.hpp>
#include <hyprland/src/desktop/view/LayerSurface.hpp>
#include <hyprland/src/event/EventBus.hpp>
#include <hyprland/src/output/Monitor.hpp>
#include <hyprland/src/plugins/PluginAPI.hpp>
#include <hyprland/src/render/Context.hpp>
#include <hyprland/src/render/Framebuffer.hpp>
#include <hyprland/src/render/Renderer.hpp>
#include <hyprland/src/render/pass/Pass.hpp>
#include <hyprland/src/render/pass/PassElement.hpp>

namespace {

using Clock = std::chrono::steady_clock;

HANDLE g_handle = nullptr;
CHyprSignalListener g_preListener;
CHyprSignalListener g_stageListener;

float sampleBezierAxis(float t, float p1, float p2) {
    const float u = 1.0f - t;
    return 3.0f * u * u * t * p1 + 3.0f * u * t * t * p2 + t * t * t;
}

float evalCubicBezier(float x, float x1, float y1, float x2, float y2) {
    if (x <= 0.0f) return 0.0f;
    if (x >= 1.0f) return 1.0f;
    float lo = 0.0f;
    float hi = 1.0f;
    for (int i = 0; i < 12; ++i) {
        const float mid = 0.5f * (lo + hi);
        if (sampleBezierAxis(mid, x1, x2) < x)
            lo = mid;
        else
            hi = mid;
    }
    return sampleBezierAxis(0.5f * (lo + hi), y1, y2);
}

// Android ScreenRotationAnimation curves:
//   turn: fast-out-slow-in (0.2, 0.0, 0.0, 1.0), 283ms (90 deg) / 383ms (180 deg)
//   fade: accelerate out (0.57, 0.0, 0.71, 0.43), 130ms
float easeTurn(float p) { return evalCubicBezier(p, 0.2f, 0.0f, 0.0f, 1.0f); }
float easeFadeOut(float p) { return evalCubicBezier(p, 0.57f, 0.0f, 0.71f, 0.43f); }

struct GLStateBackup {
    GLint drawFbo = 0;
    GLint readFbo = 0;
    GLint viewport[4] = {0, 0, 0, 0};
    GLint program = 0;
    GLint vao = 0;
    GLint arrayBuf = 0;
    GLint activeTex = 0;
    GLint tex2D = 0;
    GLint blendSrcRgb = 0;
    GLint blendDstRgb = 0;
    GLint blendSrcA = 0;
    GLint blendDstA = 0;
    GLint blendEqRgb = 0;
    GLint blendEqA = 0;
    GLboolean blendEnabled = GL_FALSE;
    GLboolean scissorEnabled = GL_FALSE;
    GLboolean depthEnabled = GL_FALSE;
    GLboolean cullEnabled = GL_FALSE;
    GLboolean colorMask[4] = {GL_TRUE, GL_TRUE, GL_TRUE, GL_TRUE};

    void save() {
        glGetIntegerv(GL_DRAW_FRAMEBUFFER_BINDING, &drawFbo);
        glGetIntegerv(GL_READ_FRAMEBUFFER_BINDING, &readFbo);
        glGetIntegerv(GL_VIEWPORT, viewport);
        glGetIntegerv(GL_CURRENT_PROGRAM, &program);
        glGetIntegerv(GL_VERTEX_ARRAY_BINDING, &vao);
        glGetIntegerv(GL_ARRAY_BUFFER_BINDING, &arrayBuf);
        glGetIntegerv(GL_ACTIVE_TEXTURE, &activeTex);
        glActiveTexture(GL_TEXTURE0);
        glGetIntegerv(GL_TEXTURE_BINDING_2D, &tex2D);
        glGetIntegerv(GL_BLEND_SRC_RGB, &blendSrcRgb);
        glGetIntegerv(GL_BLEND_DST_RGB, &blendDstRgb);
        glGetIntegerv(GL_BLEND_SRC_ALPHA, &blendSrcA);
        glGetIntegerv(GL_BLEND_DST_ALPHA, &blendDstA);
        glGetIntegerv(GL_BLEND_EQUATION_RGB, &blendEqRgb);
        glGetIntegerv(GL_BLEND_EQUATION_ALPHA, &blendEqA);
        blendEnabled = glIsEnabled(GL_BLEND);
        scissorEnabled = glIsEnabled(GL_SCISSOR_TEST);
        depthEnabled = glIsEnabled(GL_DEPTH_TEST);
        cullEnabled = glIsEnabled(GL_CULL_FACE);
        glGetBooleanv(GL_COLOR_WRITEMASK, colorMask);
    }

    void restore() const {
        glBindFramebuffer(GL_DRAW_FRAMEBUFFER, static_cast<GLuint>(drawFbo));
        glBindFramebuffer(GL_READ_FRAMEBUFFER, static_cast<GLuint>(readFbo));
        glViewport(viewport[0], viewport[1], viewport[2], viewport[3]);
        glUseProgram(static_cast<GLuint>(program));
        glBindVertexArray(static_cast<GLuint>(vao));
        glBindBuffer(GL_ARRAY_BUFFER, static_cast<GLuint>(arrayBuf));
        glActiveTexture(GL_TEXTURE0);
        glBindTexture(GL_TEXTURE_2D, static_cast<GLuint>(tex2D));
        glActiveTexture(static_cast<GLenum>(activeTex));
        glBlendFuncSeparate(static_cast<GLenum>(blendSrcRgb), static_cast<GLenum>(blendDstRgb),
                            static_cast<GLenum>(blendSrcA), static_cast<GLenum>(blendDstA));
        glBlendEquationSeparate(static_cast<GLenum>(blendEqRgb), static_cast<GLenum>(blendEqA));
        if (blendEnabled) glEnable(GL_BLEND); else glDisable(GL_BLEND);
        if (scissorEnabled) glEnable(GL_SCISSOR_TEST); else glDisable(GL_SCISSOR_TEST);
        if (depthEnabled) glEnable(GL_DEPTH_TEST); else glDisable(GL_DEPTH_TEST);
        if (cullEnabled) glEnable(GL_CULL_FACE); else glDisable(GL_CULL_FACE);
        glColorMask(colorMask[0], colorMask[1], colorMask[2], colorMask[3]);
    }
};

struct SnapshotTex {
    GLuint tex = 0;
    GLuint fbo = 0;
    int w = 0;
    int h = 0;

    bool ensure(int wantW, int wantH) {
        if (wantW <= 0 || wantH <= 0) return false;
        if (tex != 0 && fbo != 0 && w == wantW && h == wantH) return true;
        if (tex == 0) glGenTextures(1, &tex);
        if (fbo == 0) glGenFramebuffers(1, &fbo);
        glBindTexture(GL_TEXTURE_2D, tex);
        glTexImage2D(GL_TEXTURE_2D, 0, GL_RGBA8, wantW, wantH, 0, GL_RGBA, GL_UNSIGNED_BYTE, nullptr);
        glTexParameteri(GL_TEXTURE_2D, GL_TEXTURE_MIN_FILTER, GL_LINEAR);
        glTexParameteri(GL_TEXTURE_2D, GL_TEXTURE_MAG_FILTER, GL_LINEAR);
        glTexParameteri(GL_TEXTURE_2D, GL_TEXTURE_WRAP_S, GL_CLAMP_TO_EDGE);
        glTexParameteri(GL_TEXTURE_2D, GL_TEXTURE_WRAP_T, GL_CLAMP_TO_EDGE);
        glBindFramebuffer(GL_FRAMEBUFFER, fbo);
        glFramebufferTexture2D(GL_FRAMEBUFFER, GL_COLOR_ATTACHMENT0, GL_TEXTURE_2D, tex, 0);
        if (glCheckFramebufferStatus(GL_FRAMEBUFFER) != GL_FRAMEBUFFER_COMPLETE) {
            return false;
        }
        w = wantW;
        h = wantH;
        return true;
    }
};

struct AnimState {
    bool glReady = false;
    bool glFailed = false;
    GLuint prog = 0;
    GLuint vao = 0;
    GLuint vbo = 0;
    GLint locTexSize = -1;
    GLint locFbSize = -1;
    GLint locAngle = -1;
    GLint locScale = -1;
    GLint locAlpha = -1;
    GLint locSampler = -1;

    SnapshotTex oldSnap;
    SnapshotTex newSnap;

    std::string monitorName;
    bool hasSnap = false;
    wl_output_transform lastTransform = WL_OUTPUT_TRANSFORM_NORMAL;
    int lastFbW = 0;
    int lastFbH = 0;
    Clock::time_point lastCapture{};

    bool animating = false;
    Clock::time_point animStart{};
    bool holdDone = false;
    float turnStartMs = 0.0f;
    float lastHoldMs = 0.0f;
    int minHoldMs = 110;
    int maxHoldMs = 360;
    int turnMs = 283;
    int fadeMs = 130;
    int animFrames = 0;
    bool lastSwapped = false;
    int newFbW = 0;
    int newFbH = 0;
    wl_output_transform fromTransform = WL_OUTPUT_TRANSFORM_NORMAL;
    wl_output_transform toTransform = WL_OUTPUT_TRANSFORM_NORMAL;
    float deltaRad = 0.0f;
};

AnimState g_state;

void writeStateFile(const char* phase) {
    std::ofstream out("/tmp/tb323fu-rotanim.state", std::ios::trunc);
    if (!out) return;
    out << "phase=" << phase << '\n'
        << "fromT=" << static_cast<int>(g_state.fromTransform) << '\n'
        << "toT=" << static_cast<int>(g_state.toTransform) << '\n'
        << "oldFb=" << g_state.lastFbW << 'x' << g_state.lastFbH << '\n'
        << "newFb=" << g_state.newFbW << 'x' << g_state.newFbH << '\n'
        << "holdMs=" << static_cast<int>(std::round(g_state.lastHoldMs)) << '\n'
        << "animFrames=" << g_state.animFrames << '\n'
        << "swapped=" << (g_state.lastSwapped ? 1 : 0) << '\n';
}

bool isInternalMonitor(const PHLMONITOR& mon) {
    if (!mon) return false;
    if (!g_state.monitorName.empty()) return mon->m_name == g_state.monitorName;
    return mon->m_name.starts_with("DSI-") || mon->m_name.starts_with("eDP-");
}

bool layersReadyForOrientation(const PHLMONITOR& mon) {
    if (!mon) return true;
    const double mw = mon->m_size.x;
    const double mh = mon->m_size.y;
    if (mw <= 0.0 || mh <= 0.0 || std::abs(mw - mh) < 2.0) return true;
    const bool monLandscape = (mw > mh);
    for (size_t layerIdx : {size_t{0}, size_t{2}}) {
        for (const auto& lsRef : mon->m_layerSurfaceLayers[layerIdx]) {
            const auto ls = lsRef.lock();
            if (!ls || !ls->mapped()) continue;
            const double lw = ls->m_geometry.w;
            const double lh = ls->m_geometry.h;
            if (lw <= 0.0 || lh <= 0.0 || std::abs(lw - lh) < 2.0) continue;
            if (lw > mw * 0.5 || lh > mh * 0.5) {
                const bool lsLandscape = (lw > lh);
                if (lsLandscape != monLandscape) return false;
            }
        }
    }
    return true;
}

GLuint compileShader(GLenum type, const char* src) {
    GLuint s = glCreateShader(type);
    glShaderSource(s, 1, &src, nullptr);
    glCompileShader(s);
    GLint ok = 0;
    glGetShaderiv(s, GL_COMPILE_STATUS, &ok);
    if (!ok) {
        glDeleteShader(s);
        return 0;
    }
    return s;
}

bool ensureGLResources() {
    if (g_state.glReady) return true;
    if (g_state.glFailed) return false;

    static constexpr const char* kVertSrc = R"GLSL(#version 300 es
layout(location = 0) in vec2 aCorner;
layout(location = 1) in vec2 aUV;
uniform vec2 uTexSize;
uniform vec2 uFbSize;
uniform float uAngle;
uniform float uScale;
out vec2 vUV;
void main() {
    vec2 p = (aCorner - 0.5) * uTexSize * uScale;
    float c = cos(uAngle);
    float s = sin(uAngle);
    vec2 rot = vec2(p.x * c - p.y * s, p.x * s + p.y * c);
    vec2 ndc = (rot / max(uFbSize, vec2(1.0))) * 2.0;
    gl_Position = vec4(ndc, 0.0, 1.0);
    vUV = aUV;
}
)GLSL";

    static constexpr const char* kFragSrc = R"GLSL(#version 300 es
precision mediump float;
in vec2 vUV;
uniform sampler2D uTex;
uniform float uAlpha;
out vec4 fragColor;
void main() {
    vec4 col = texture(uTex, vUV);
    fragColor = vec4(col.rgb * uAlpha, uAlpha);
}
)GLSL";

    GLuint vs = compileShader(GL_VERTEX_SHADER, kVertSrc);
    GLuint fs = compileShader(GL_FRAGMENT_SHADER, kFragSrc);
    if (!vs || !fs) {
        if (vs) glDeleteShader(vs);
        if (fs) glDeleteShader(fs);
        g_state.glFailed = true;
        return false;
    }
    GLuint prog = glCreateProgram();
    glAttachShader(prog, vs);
    glAttachShader(prog, fs);
    glLinkProgram(prog);
    glDeleteShader(vs);
    glDeleteShader(fs);
    GLint ok = 0;
    glGetProgramiv(prog, GL_LINK_STATUS, &ok);
    if (!ok) {
        glDeleteProgram(prog);
        g_state.glFailed = true;
        return false;
    }

    static constexpr float kQuad[] = {
        0.0f, 0.0f, 0.0f, 0.0f,
        1.0f, 0.0f, 1.0f, 0.0f,
        0.0f, 1.0f, 0.0f, 1.0f,
        1.0f, 1.0f, 1.0f, 1.0f,
    };

    GLuint vao = 0, vbo = 0;
    glGenVertexArrays(1, &vao);
    glGenBuffers(1, &vbo);
    glBindVertexArray(vao);
    glBindBuffer(GL_ARRAY_BUFFER, vbo);
    glBufferData(GL_ARRAY_BUFFER, sizeof(kQuad), kQuad, GL_STATIC_DRAW);
    glEnableVertexAttribArray(0);
    glVertexAttribPointer(0, 2, GL_FLOAT, GL_FALSE, 4 * sizeof(float), reinterpret_cast<const void*>(0));
    glEnableVertexAttribArray(1);
    glVertexAttribPointer(1, 2, GL_FLOAT, GL_FALSE, 4 * sizeof(float), reinterpret_cast<const void*>(2 * sizeof(float)));

    g_state.prog = prog;
    g_state.vao = vao;
    g_state.vbo = vbo;
    g_state.locTexSize = glGetUniformLocation(prog, "uTexSize");
    g_state.locFbSize = glGetUniformLocation(prog, "uFbSize");
    g_state.locAngle = glGetUniformLocation(prog, "uAngle");
    g_state.locScale = glGetUniformLocation(prog, "uScale");
    g_state.locAlpha = glGetUniformLocation(prog, "uAlpha");
    g_state.locSampler = glGetUniformLocation(prog, "uTex");
    g_state.glReady = true;
    return true;
}

void drawSnapshotQuad(GLuint tex, float texW, float texH, float fbW, float fbH,
                      float angleRad, float scale, float alpha) {
    glActiveTexture(GL_TEXTURE0);
    glBindTexture(GL_TEXTURE_2D, tex);
    glUniform1i(g_state.locSampler, 0);
    glUniform2f(g_state.locTexSize, texW, texH);
    glUniform2f(g_state.locFbSize, fbW, fbH);
    glUniform1f(g_state.locAngle, angleRad);
    glUniform1f(g_state.locScale, scale);
    glUniform1f(g_state.locAlpha, alpha);
    glDrawArrays(GL_TRIANGLE_STRIP, 0, 4);
}

int rotationStepDiff(wl_output_transform fromT, wl_output_transform toT) {
    const int a = static_cast<int>(fromT) & 3;
    const int b = static_cast<int>(toT) & 3;
    return (b - a) & 3;
}

// OpenGL NDC with top-origin FBO (top bar at NDC y=-1):
//   step 1 (0 -> 1, portrait to left-up)  -> +pi/2
//   step 3 (1 -> 0, left-up to portrait)  -> -pi/2 (places old top bar on LEFT edge)
float stepToDeltaRad(int step) {
    constexpr float kHalfPi = 1.5707963267948966f;
    if (step == 1) return kHalfPi;
    if (step == 2) return 2.0f * kHalfPi;
    if (step == 3) return -kHalfPi;
    return 0.0f;
}

void blitToSnapshot(GLint srcFbo, int fbW, int fbH, SnapshotTex& dst) {
    if (!dst.ensure(fbW, fbH)) return;
    glBindFramebuffer(GL_READ_FRAMEBUFFER, static_cast<GLuint>(srcFbo));
    glBindFramebuffer(GL_DRAW_FRAMEBUFFER, dst.fbo);
    glBlitFramebuffer(0, 0, fbW, fbH, 0, 0, fbW, fbH, GL_COLOR_BUFFER_BIT, GL_LINEAR);
}

class CRotAnimPassElement final : public IPassElement {
  public:
    explicit CRotAnimPassElement(PHLMONITOR monitor) : m_monitor(monitor) {}

    bool needsLiveBlur(Render::CRenderContext&) override { return false; }
    bool needsPrecomputeBlur(Render::CRenderContext&) override { return false; }
    const char* passName() override { return "CRotAnimPassElement"; }
    ePassElementType type() override { return EK_CUSTOM; }
    bool undiscardable(Render::CRenderContext&) override { return true; }
    bool disableSimplification(Render::CRenderContext&) override { return true; }
    bool requiresFullDamage(Render::CRenderContext&) override { return g_state.animating; }

    std::vector<UP<IPassElement>> draw(Render::CRenderContext& ctx) override {
        const auto mon = m_monitor.lock();
        if (!mon || !isInternalMonitor(mon) || ctx.m_renderingSnapshot || ctx.m_renderingCapture || ctx.m_gl.fakeFrame) {
            return {};
        }

        GLStateBackup backup;
        backup.save();

        if (ctx.m_data.mainFB) {
            ctx.m_data.mainFB->bind();
        }
        GLint targetFbo = 0;
        glGetIntegerv(GL_DRAW_FRAMEBUFFER_BINDING, &targetFbo);

        const int fbW = ctx.m_data.mainFB && ctx.m_data.mainFB->m_size.x > 0
            ? static_cast<int>(ctx.m_data.mainFB->m_size.x)
            : backup.viewport[2];
        const int fbH = ctx.m_data.mainFB && ctx.m_data.mainFB->m_size.y > 0
            ? static_cast<int>(ctx.m_data.mainFB->m_size.y)
            : backup.viewport[3];

        if (fbW < 64 || fbH < 64 || !ensureGLResources()) {
            backup.restore();
            return {};
        }

        const auto now = Clock::now();
        if (!g_state.animating) {
            const auto sinceMs = g_state.hasSnap
                ? std::chrono::duration_cast<std::chrono::milliseconds>(now - g_state.lastCapture).count()
                : 10000;
            if (!g_state.hasSnap || sinceMs >= 60 || g_state.lastFbW != fbW || g_state.lastFbH != fbH) {
                blitToSnapshot(targetFbo, fbW, fbH, g_state.oldSnap);
                g_state.hasSnap = (g_state.oldSnap.w > 0 && g_state.oldSnap.h > 0);
                g_state.lastFbW = fbW;
                g_state.lastFbH = fbH;
                g_state.lastTransform = mon->m_transform;
                g_state.lastCapture = now;
            }
            backup.restore();
            return {};
        }

        const float elapsedMs = static_cast<float>(
            std::chrono::duration_cast<std::chrono::microseconds>(now - g_state.animStart).count()) / 1000.0f;

        if (!g_state.holdDone) {
            const bool ready = (elapsedMs >= static_cast<float>(g_state.minHoldMs) && layersReadyForOrientation(mon));
            if (ready || elapsedMs >= static_cast<float>(g_state.maxHoldMs)) {
                g_state.holdDone = true;
                g_state.turnStartMs = elapsedMs;
                g_state.lastHoldMs = elapsedMs;
            }
        }

        g_state.newFbW = fbW;
        g_state.newFbH = fbH;
        const bool swapped = ((g_state.lastFbW > g_state.lastFbH) != (fbW > fbH));
        g_state.lastSwapped = swapped;

        if (!g_state.hasSnap || (g_state.holdDone && (elapsedMs - g_state.turnStartMs) >= static_cast<float>(g_state.turnMs))) {
            g_state.animating = false;
            g_state.animFrames += 1;
            writeStateFile("done");
            blitToSnapshot(targetFbo, fbW, fbH, g_state.oldSnap);
            g_state.hasSnap = (g_state.oldSnap.w > 0 && g_state.oldSnap.h > 0);
            g_state.lastFbW = fbW;
            g_state.lastFbH = fbH;
            g_state.lastCapture = now;
            backup.restore();
            return {};
        }

        g_state.animFrames += 1;
        blitToSnapshot(targetFbo, fbW, fbH, g_state.newSnap);

        glBindFramebuffer(GL_DRAW_FRAMEBUFFER, static_cast<GLuint>(targetFbo));
        glViewport(0, 0, fbW, fbH);
        glDisable(GL_SCISSOR_TEST);
        glDisable(GL_DEPTH_TEST);
        glDisable(GL_CULL_FACE);
        glColorMask(GL_TRUE, GL_TRUE, GL_TRUE, GL_TRUE);
        glClearColor(0.0f, 0.0f, 0.0f, 1.0f);
        glClear(GL_COLOR_BUFFER_BIT);

        glUseProgram(g_state.prog);
        glBindVertexArray(g_state.vao);

        const float fFbW = static_cast<float>(fbW);
        const float fFbH = static_cast<float>(fbH);
        const float oldW = static_cast<float>(g_state.oldSnap.w);
        const float oldH = static_cast<float>(g_state.oldSnap.h);
        const float newW = static_cast<float>(g_state.newSnap.w);
        const float newH = static_cast<float>(g_state.newSnap.h);
        const float oldStartAngle = swapped ? g_state.deltaRad : 0.0f;

        if (!g_state.holdDone) {
            glDisable(GL_BLEND);
            drawSnapshotQuad(g_state.oldSnap.tex, oldW, oldH, fFbW, fFbH, oldStartAngle, 1.0f, 1.0f);
        } else {
            const float turnElapsed = elapsedMs - g_state.turnStartMs;
            const float t = std::clamp(turnElapsed / static_cast<float>(g_state.turnMs), 0.0f, 1.0f);
            const float e = easeTurn(t);
            const float ft = std::clamp(turnElapsed / static_cast<float>(g_state.fadeMs), 0.0f, 1.0f);
            const float oldAlpha = 1.0f - easeFadeOut(ft);

            const float newAngle = -g_state.deltaRad * (1.0f - e);
            const float oldAngle = oldStartAngle + g_state.deltaRad * e;
            const float newScale = 0.86f + 0.14f * e;
            const float oldScale = 1.0f + 0.08f * e;

            glDisable(GL_BLEND);
            if (g_state.newSnap.tex != 0) {
                drawSnapshotQuad(g_state.newSnap.tex, newW, newH, fFbW, fFbH, newAngle, newScale, 1.0f);
            }
            if (oldAlpha > 0.004f) {
                glEnable(GL_BLEND);
                glBlendFuncSeparate(GL_ONE, GL_ONE_MINUS_SRC_ALPHA, GL_ONE, GL_ONE_MINUS_SRC_ALPHA);
                glBlendEquationSeparate(GL_FUNC_ADD, GL_FUNC_ADD);
                drawSnapshotQuad(g_state.oldSnap.tex, oldW, oldH, fFbW, fFbH, oldAngle, oldScale, oldAlpha);
            }
        }

        backup.restore();
        return {};
    }

  private:
    PHLMONITORREF m_monitor;
};

void onRenderPre(PHLMONITOR mon) {
    if (!isInternalMonitor(mon)) return;
    if (g_state.monitorName.empty()) {
        g_state.monitorName = mon->m_name;
    }

    const auto now = Clock::now();
    if (g_state.hasSnap && mon->m_transform != g_state.lastTransform) {
        const int step = rotationStepDiff(g_state.lastTransform, mon->m_transform);
        if (step != 0) {
            g_state.fromTransform = g_state.lastTransform;
            g_state.toTransform = mon->m_transform;
            g_state.deltaRad = stepToDeltaRad(step);
            g_state.animStart = now;
            g_state.holdDone = false;
            g_state.turnStartMs = 0.0f;
            g_state.lastHoldMs = 0.0f;
            g_state.minHoldMs = 110;
            g_state.maxHoldMs = 360;
            g_state.turnMs = (step == 2) ? 383 : 283;
            g_state.fadeMs = 130;
            g_state.animFrames = 0;
            g_state.newFbW = 0;
            g_state.newFbH = 0;
            g_state.lastSwapped = false;
            g_state.animating = true;
            mon->m_solitaryClient.reset();
            mon->m_forceFullFrames = std::max(mon->m_forceFullFrames, 2);
            writeStateFile("start");
        }
        g_state.lastTransform = mon->m_transform;
    }

    if (g_state.animating) {
        mon->m_solitaryClient.reset();
        mon->m_forceFullFrames = std::max(mon->m_forceFullFrames, 2);
    }
}

void onRenderStage(const Event::SRenderStageEvent& ev) {
    if (!ev.monitor || !isInternalMonitor(ev.monitor)) return;

    if (ev.stage == RENDER_POST) {
        if (g_state.animating && ev.monitor->m_dpmsStatus && g_pHyprRenderer) {
            g_pHyprRenderer->damageMonitor(ev.monitor);
            ev.monitor->scheduleFrame();
        }
        return;
    }

    if (ev.stage == RENDER_LAST_MOMENT && ev.context.has_value()) {
        Render::IHyprRenderer::addPassElement(ev.context->get(), makeUnique<CRotAnimPassElement>(ev.monitor));
    }
}

} // namespace

APICALL EXPORT std::string PLUGIN_API_VERSION() {
    return HYPRLAND_API_VERSION;
}

APICALL EXPORT PLUGIN_DESCRIPTION_INFO PLUGIN_INIT(HANDLE handle) {
    g_handle = handle;
    g_preListener = Event::bus()->m_events.render.pre.listen(onRenderPre);
    g_stageListener = Event::bus()->m_events.render.stage.listen(onRenderStage);
    return {"tb323fu-rotanim", "TB323FU 120 FPS hold-last-frame rotation animation", "omarchy-y700-gen5", "0.3.0"};
}

APICALL EXPORT void PLUGIN_EXIT() {
    g_preListener.reset();
    g_stageListener.reset();
    g_state.animating = false;
    g_state.hasSnap = false;
    g_state.glReady = false;
}
