#include "crispembed.h"

#include <algorithm>
#include <cmath>
#include <cstdint>
#include <memory>
#include <string>
#include <vector>

// The PP-OCRv6 detector ABI below matches CrispEmbed 0.17.19 (c364feb).
// Keep the declaration and the raw-image tests in sync with that release.
namespace ppocrv6_det {
struct box {
    float x, y, w, h, score;
    float qx[4] = {}, qy[4] = {};
};
struct context;
context *init(const char *, int);
void free(context *);
std::vector<box> detect_raw(context *, const uint8_t *, int, int, int, float);
}

namespace ocr_crop {
std::vector<uint8_t> extract_quad(const uint8_t *, int, int, int, const float *,
                                  const float *, int, int *, int *);
std::vector<uint8_t> extract(const uint8_t *, int, int, int, int, int, int, int,
                             int, int *, int *);
}

extern "C" {
struct ppocrv6_ocr_context;
ppocrv6_ocr_context *ppocrv6_ocr_init(const char *, int);
void ppocrv6_ocr_free(ppocrv6_ocr_context *);
const char *ppocrv6_ocr_recognize_raw(ppocrv6_ocr_context *, const uint8_t *,
                                      int, int, int, int *);
}

namespace {
constexpr int maxSide = 1536;
constexpr size_t maxLines = 64;
constexpr size_t maxOutput = 16384;

struct LineOcr {
    std::unique_ptr<ppocrv6_det::context, decltype(&ppocrv6_det::free)>
        detector{nullptr, ppocrv6_det::free};
    std::unique_ptr<ppocrv6_ocr_context, decltype(&ppocrv6_ocr_free)>
        paddle{nullptr, ppocrv6_ocr_free};
    std::unique_ptr<void, decltype(&crispembed_ocr_model_free)>
        tesseract{nullptr, crispembed_ocr_model_free};
    std::string output;
};

bool validBox(const ppocrv6_det::box &box, int width, int height) {
    return std::isfinite(box.x) && std::isfinite(box.y) &&
           box.x >= 0 && box.x < width && box.y >= 0 && box.y < height &&
           box.w >= 1 && box.w <= maxSide && box.h >= 1 && box.h <= maxSide;
}
}

extern "C" void *crispoffice_line_ocr_init(const char *detector, const char *recognizer,
                                        int tesseract) {
    try {
        auto context = std::make_unique<LineOcr>();
        context->detector.reset(ppocrv6_det::init(detector, 2));
        if (!context->detector) return nullptr;
        if (tesseract) {
            context->tesseract.reset(crispembed_ocr_model_init(recognizer, 2));
            if (!context->tesseract) return nullptr;
        } else {
            context->paddle.reset(ppocrv6_ocr_init(recognizer, 2));
            if (!context->paddle) return nullptr;
        }
        return context.release();
    } catch (...) {
        return nullptr;
    }
}

extern "C" void crispoffice_line_ocr_free(void *context) {
    delete static_cast<LineOcr *>(context);
}

using LineSink = void (*)(void *, const char *, int, const float *,
                          const uint8_t *, int, int, int);

extern "C" const char *crispoffice_line_ocr_recognize(void *context, const uint8_t *rgba,
    int width, int height, int pdfPage, int *length, LineSink sink, void *target) {
    *length = 0;
    if (!context || !rgba || width < 1 || height < 1 ||
        width > maxSide || height > maxSide) return nullptr;
    try {
        auto &ocr = *static_cast<LineOcr *>(context);
        const int sourceWidth = width;
        int left = 0, top = 0;
        if (pdfPage) {
            int minX = width, minY = height, maxX = -1, maxY = -1;
            for (int y = 0; y < height; ++y) {
                for (int x = 0; x < width; ++x) {
                    const auto *pixel = rgba + (y * width + x) * 4;
                    if (std::min({pixel[0], pixel[1], pixel[2]}) >= 245) continue;
                    minX = std::min(minX, x);
                    minY = std::min(minY, y);
                    maxX = std::max(maxX, x);
                    maxY = std::max(maxY, y);
                }
            }
            if (maxX < 0) return nullptr;
            // Remove blank margins while retaining context near page edges.
            constexpr int margin = 32;
            left = std::max(0, minX - margin);
            top = std::max(0, minY - margin);
            width = std::min(width, maxX + margin + 1) - left;
            height = std::min(height, maxY + margin + 1) - top;
        }
        // The PP detector graph expects 32-pixel-aligned geometry. White
        // padding keeps coordinates in the original image's pixel space.
        const int stride = (width + 31) / 32 * 32;
        const int rows = (height + 31) / 32 * 32;
        std::vector<uint8_t> rgb(stride * rows * 3, 255);
        for (int y = 0; y < height; ++y) {
            const auto *source = rgba + ((y + top) * sourceWidth + left) * 4;
            auto *target = rgb.data() + y * stride * 3;
            for (int x = 0; x < width; ++x) {
                std::copy_n(source + x * 4, 3, target + x * 3);
            }
        }

        auto boxes = ppocrv6_det::detect_raw(ocr.detector.get(), rgb.data(), stride, rows, 3, 0.3f);
        boxes.erase(std::remove_if(boxes.begin(), boxes.end(), [&](const auto &box) {
            return !validBox(box, width, height);
        }), boxes.end());
        std::stable_sort(boxes.begin(), boxes.end(), [](const auto &a, const auto &b) {
            if (a.y != b.y) return a.y < b.y;
            return a.x < b.x;
        });

        ocr.output.clear();
        const auto limit = pdfPage ? maxLines * 2 : maxLines;
        for (size_t index = 0; index < std::min(limit, boxes.size()); ++index) {
            const auto &box = boxes[index];
            int cw = 0, ch = 0, size = 0;
            const auto validQuad = [&] {
                for (int corner = 0; corner < 4; ++corner) {
                    const auto x = box.qx[corner], y = box.qy[corner];
                    if (!std::isfinite(x) || !std::isfinite(y) ||
                        x < -1 || x > stride || y < -1 || y > rows) return false;
                }
                return std::hypot(box.qx[1] - box.qx[0], box.qy[1] - box.qy[0]) > 1;
            };
            const bool rectified = validQuad();
            auto crop = rectified
                ? ocr_crop::extract_quad(rgb.data(), stride, rows, 3, box.qx, box.qy, 2, &cw, &ch)
                : ocr_crop::extract(rgb.data(), stride, rows, 3, int(box.x), int(box.y),
                                    int(box.w), int(box.h), 2, &cw, &ch);
            if (crop.empty()) continue;
            const auto *text = ocr.paddle
                ? ppocrv6_ocr_recognize_raw(ocr.paddle.get(), crop.data(), cw, ch, 3, &size)
                : crispembed_ocr_model_recognize(ocr.tesseract.get(), crop.data(), cw, ch, 3, &size);
            if (!text || size <= 0) continue;
            if (ocr.output.size() + size + 1 > maxOutput) break;
            if (!ocr.output.empty()) ocr.output.push_back('\n');
            ocr.output.append(text, size);
            if (sink) {
                const float x = float(left + std::max(0, int(box.x) - 2));
                const float y = float(top + std::max(0, int(box.y) - 2));
                float points[8] = {x, y, x + cw - 1, y,
                                   x + cw - 1, y + ch - 1, x, y + ch - 1};
                if (rectified) {
                    // Same corner order as the recognizer's crop warp.
                    int order[4] = {};
                    for (int i = 1; i < 4; ++i) {
                        const float sum = box.qx[i] + box.qy[i];
                        const float diff = box.qx[i] - box.qy[i];
                        if (sum < box.qx[order[0]] + box.qy[order[0]]) order[0] = i;
                        if (diff > box.qx[order[1]] - box.qy[order[1]]) order[1] = i;
                        if (sum > box.qx[order[2]] + box.qy[order[2]]) order[2] = i;
                        if (diff < box.qx[order[3]] - box.qy[order[3]]) order[3] = i;
                    }
                    for (int i = 0; i < 4; ++i) {
                        points[i * 2] = box.qx[order[i]] + left;
                        points[i * 2 + 1] = box.qy[order[i]] + top;
                    }
                }
                sink(target, text, size, points, crop.data(), cw, ch, rectified ? 2 : 0);
            }
        }
        *length = static_cast<int>(ocr.output.size());
        return ocr.output.c_str();
    } catch (...) {
        return nullptr;
    }
}
