#pragma once
#include <gbm.h>
#include <png.h>
#include <cstring>
#include <memory>
#include <new>

// Only called for a newly allocated, never presented XRGB8888 swapchain.
// Decode before mapping so even a truncated image leaves the buffer untouched.
namespace Odyssey {
constexpr int width = 2880, height = 1800, rowBytes = width * 4;

template<typename Buffer>
bool paint(Buffer& buffer, const char* path) {
    png_image image{};
    image.version = PNG_IMAGE_VERSION;
    std::unique_ptr<png_image, decltype(&png_image_free)> cleanup(&image, png_image_free);
    if (!png_image_begin_read_from_file(&image, path) || image.width != width || image.height != height)
        return false;
    image.format = PNG_FORMAT_BGRA;
    std::unique_ptr<unsigned char[]> pixels(new (std::nothrow) unsigned char[rowBytes * height]);
    if (!pixels || !png_image_finish_read(&image, nullptr, pixels.get(), 0, nullptr))
        return false;

    auto [dst, format, bytes] = buffer.beginDataPtr(GBM_BO_TRANSFER_WRITE);
    if (!dst)
        return false;
    const auto stride = bytes / height;
    const bool valid = format == GBM_FORMAT_XRGB8888 && bytes % height == 0 && stride >= rowBytes;
    if (valid) {
        for (size_t y = 0; y < height; ++y)
            std::memcpy(dst + y * stride, pixels.get() + y * rowBytes, rowBytes);
    }
    buffer.endDataPtr();
    return valid;
}
}
