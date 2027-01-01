// Hyprland loads its background asynchronously and clears the first desktop
// frames meanwhile. Supply the greeter's wallpaper as that background before
// the first frame. No overlay or input surface is needed.
#include <hyprland/src/event/EventBus.hpp>
#include <hyprland/src/output/Monitor.hpp>
#include <hyprland/src/plugins/PluginAPI.hpp>
#include <hyprland/src/render/Renderer.hpp>

#include <hyprgraphics/image/Image.hpp>

#include <drm_fourcc.h>

#include <cstdio>
#include <filesystem>
#include <stdexcept>
#include <string>
#include <string_view>
#include <utility>

namespace {
CHyprSignalListener stage;

uint32_t drmFormat(Hyprgraphics::ePixelFormat format) {
    switch (format) {
        case Hyprgraphics::PIXEL_FORMAT_ARGB8888: return DRM_FORMAT_ARGB8888;
        case Hyprgraphics::PIXEL_FORMAT_XRGB8888: return DRM_FORMAT_XRGB8888;
        case Hyprgraphics::PIXEL_FORMAT_ABGR8888: return DRM_FORMAT_ABGR8888;
        case Hyprgraphics::PIXEL_FORMAT_XBGR8888: return DRM_FORMAT_XBGR8888;
    }
    return DRM_FORMAT_ARGB8888;
}

// The greeter shows the image published for each output, or the default one.
auto publishedWallpaper(const std::string& output) {
    const std::filesystem::path assets = "/var/cache/shell-greeter/current";
    decltype(g_pHyprRenderer->loadAsset("")) texture;
    for (const auto& path : {assets / "outputs" / output, assets / "wallpaper"}) {
        std::error_code error;
        if (!std::filesystem::is_regular_file(path, error))
            continue;
        Hyprgraphics::CImage image(path.string());
        if (!image.success())
            continue;
        const auto pixels = image.buffer();
        texture = g_pHyprRenderer->createTexture(drmFormat(pixels->format()), pixels->data().data(), pixels->stride(), pixels->size());
        if (texture && texture->ok())
            break;
    }
    return texture;
}

void seedBackground(const Event::SRenderStageEvent& event) {
    const auto& monitor = event.monitor;
    if (event.stage == RENDER_PRE && monitor->m_zoomAnimProgress->value() != 1.F) {
        // Hyprland resets the startup zoom on each of its first five flips.
        // Match the already visible wallpaper at its final scale immediately.
        monitor->m_zoomAnimProgress->setValueAndWarp(1.F);
    }

    if (event.stage != RENDER_BEGIN || monitor->m_background)
        return;

    // Upload with the render context current. The monitor keeps the texture
    // when the desktop config reload removes this listener.
    auto texture = publishedWallpaper(monitor->m_name);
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
