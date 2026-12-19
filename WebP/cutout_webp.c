// A thin wrapper over libwebp, which macOS can read but not write. build.sh compiles it, with the
// static libwebp, into CutoutWebP.dylib, and Cutout loads that when asked for a WebP file.
// libwebp is BSD-licensed (see NOTICE.md).

#include <stddef.h>
#include <stdint.h>
#include <webp/encode.h>

// Encodes straight (not premultiplied) RGBA. Returns the size of the result, or 0 on failure.
// The bytes belong to libwebp: give them back with cutout_webp_free.
size_t cutout_webp_encode(const uint8_t *rgba, int width, int height, int stride,
                          float quality, int lossless, uint8_t **output) {
    if (lossless) return WebPEncodeLosslessRGBA(rgba, width, height, stride, output);
    return WebPEncodeRGBA(rgba, width, height, stride, quality, output);
}

void cutout_webp_free(void *bytes) {
    WebPFree(bytes);
}
