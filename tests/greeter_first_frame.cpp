// Offscreen only. Uses the laptop's render node, never a display or DRM master.
#include "../tools/greeter/boot/first_frame.hpp"
#include <cassert>
#include <drm_fourcc.h>
#include <fcntl.h>
#include <tuple>
#include <unistd.h>
#include <vector>

using namespace Odyssey;

struct TestBuffer {
    gbm_bo* bo;
    void* mapping = nullptr;

    auto beginDataPtr(uint32_t flags) {
        uint32_t stride = 0;
        auto pixels = static_cast<unsigned char*>(gbm_bo_map(bo, 0, 0, width, height, flags, &stride, &mapping));
        return std::tuple{pixels, gbm_bo_get_format(bo), size_t(stride) * height};
    }

    void endDataPtr() {
        gbm_bo_unmap(bo, mapping);
        mapping = nullptr;
    }
};

int main(int argc, char** argv) {
    assert(argc == 2);
    int fd = open("/dev/dri/renderD128", O_RDWR | O_CLOEXEC);
    assert(fd >= 0);
    auto dev = gbm_create_device(fd);
    assert(dev);
    uint64_t modifier = I915_FORMAT_MOD_4_TILED_LNL_CCS;
    TestBuffer buffer{gbm_bo_create_with_modifiers2(dev, width, height, GBM_FORMAT_XRGB8888, &modifier, 1,
                                                   GBM_BO_USE_SCANOUT | GBM_BO_USE_RENDERING)};
    assert(buffer.bo);
    assert(paint(buffer, argv[1]));
    assert(!paint(buffer, "/dev/null"));
    png_image image{};
    image.version = PNG_IMAGE_VERSION;
    assert(png_image_begin_read_from_file(&image, argv[1]));
    image.format = PNG_FORMAT_RGB;
    std::vector<unsigned char> expected(PNG_IMAGE_SIZE(image));
    assert(png_image_finish_read(&image, nullptr, expected.data(), 0, nullptr));
    png_image_free(&image);

    auto [pixels, format, bytes] = buffer.beginDataPtr(GBM_BO_TRANSFER_READ);
    assert(pixels && format == GBM_FORMAT_XRGB8888 && bytes >= height * rowBytes);
    for (int y = 0; y < height; ++y) {
        for (int x = 0; x < width; ++x) {
            auto pixel = pixels + y * (bytes / height) + x * 4;
            auto rgb = expected.data() + (y * width + x) * 3;
            assert(pixel[0] == rgb[2] && pixel[1] == rgb[1] && pixel[2] == rgb[0]);
        }
    }
    buffer.endDataPtr();
    gbm_bo_destroy(buffer.bo);
    gbm_device_destroy(dev);
    close(fd);
    std::printf("Verified all %d wallpaper pixels on a separate tiled GBM buffer.\n", width * height);
}
