// The first desktop render replaces Aquamarine's painted modeset buffer.
// Supply Hyprland's normal background before it can queue an asynchronous
// wall0.png load and clear the screen. No overlay or input surface is needed.
#include <hyprland/src/event/EventBus.hpp>
#include <hyprland/src/output/Monitor.hpp>
#include <hyprland/src/plugins/PluginAPI.hpp>
#include <hyprland/src/render/Renderer.hpp>

#include <cstdio>
#include <stdexcept>
#include <string_view>
#include <utility>

namespace {
CHyprSignalListener stage;

void seedBackground(const Event::SRenderStageEvent& event) {
    const auto& monitor = event.monitor;
    if (event.stage == RENDER_PRE && monitor->m_zoomAnimProgress->value() != 1.F) {
        // Hyprland resets the startup zoom on each of its first five flips.
        // Match the already visible wallpaper at its final scale immediately.
        monitor->m_zoomAnimProgress->setValueAndWarp(1.F);
    }

    if (event.stage != RENDER_BEGIN || monitor->m_background)
        return;

    // greetd binds the public boot wallpaper as wall0.png in this session.
    // Upload with the render context current. The monitor keeps the texture
    // when the desktop config reload removes this listener.
    auto texture = g_pHyprRenderer->loadAsset("wall0.png");
    if (texture && texture->ok()) {
        monitor->m_background = std::move(texture);
        monitor->m_backgroundOpacity->setValueAndWarp(1.F);
        std::fprintf(stderr, "odyssey: desktop wallpaper ready on %s\n", monitor->m_name.c_str());
    }
}
} // namespace

APICALL EXPORT std::string PLUGIN_API_VERSION() {
    return HYPRLAND_API_VERSION;
}

APICALL EXPORT PLUGIN_DESCRIPTION_INFO PLUGIN_INIT(HANDLE) {
    if (std::string_view(__hyprland_api_get_hash()) != __hyprland_api_get_client_hash())
        throw std::runtime_error("login-background: incompatible Hyprland headers");

    stage = Event::bus()->m_events.render.stage.listen(seedBackground);
    return {"login-background", "Keep the login wallpaper on the first desktop frame", "robin", "0.1.0"};
}

APICALL EXPORT void PLUGIN_EXIT() {
    stage.reset();
}
