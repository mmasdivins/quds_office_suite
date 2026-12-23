#include <algorithm>
#include <cstdint>
#include <memory>
#include <vector>

// The SheenBidi 3.0.0 C ABI exported by the pinned CrispEmbed runtime. Apple
// rejects the equivalent ICU functions of macOS as non-public.
extern "C" {
struct SBCodepointSequence {
    uint32_t encoding;
    const void *buffer;
    uintptr_t length;
};
struct _SBAlgorithm;
struct _SBParagraph;
const _SBAlgorithm *SBAlgorithmCreate(const SBCodepointSequence *);
void SBAlgorithmRelease(const _SBAlgorithm *);
const _SBParagraph *SBAlgorithmCreateParagraph(const _SBAlgorithm *, uintptr_t,
                                               uintptr_t, uint8_t);
void SBParagraphRelease(const _SBParagraph *);
uintptr_t SBParagraphGetLength(const _SBParagraph *);
const uint8_t *SBParagraphGetLevelsPtr(const _SBParagraph *);
uint32_t SBCodepointGetMirror(uint32_t);
}

namespace {
bool isParagraphSeparator(uint32_t value) {
    return value == '\n' || value == '\r' || (value >= 0x1c && value <= 0x1e) ||
           value == 0x85 || value == 0x2029;
}
}

/// Converts one line from visual left-to-right order, as the recognizer reads
/// it, to logical order in a right-to-left paragraph.
extern "C" int crispoffice_ocr_logical_rtl(const uint16_t *input, int length,
                                        uint16_t *output, int capacity) {
    if (!input || !output || length <= 0 || capacity < length) return 0;
    try {
        std::vector<uint32_t> text;
        for (int i = 0; i < length; ++i) {
            uint32_t value = input[i];
            if (value >= 0xd800 && value < 0xdc00 && i + 1 < length &&
                input[i + 1] >= 0xdc00 && input[i + 1] < 0xe000) {
                value = 0x10000 + ((value - 0xd800) << 10) + (input[++i] - 0xdc00);
            }
            text.push_back(isParagraphSeparator(value) ? ' ' : value);
        }
        // Read from the right, every right-to-left run is in logical order.
        // Only the left-to-right runs (even levels) have to be turned back.
        std::reverse(text.begin(), text.end());
        constexpr uint32_t utf32 = 2;
        constexpr uint8_t rightToLeft = 1;
        const SBCodepointSequence sequence{utf32, text.data(), text.size()};
        const std::unique_ptr<const _SBAlgorithm, decltype(&SBAlgorithmRelease)>
            algorithm(SBAlgorithmCreate(&sequence), SBAlgorithmRelease);
        if (!algorithm) return 0;
        const std::unique_ptr<const _SBParagraph, decltype(&SBParagraphRelease)>
            paragraph(SBAlgorithmCreateParagraph(algorithm.get(), 0, text.size(),
                                                 rightToLeft), SBParagraphRelease);
        if (!paragraph || SBParagraphGetLength(paragraph.get()) != text.size()) return 0;
        const auto *levels = SBParagraphGetLevelsPtr(paragraph.get());
        for (size_t start = 0; start < text.size();) {
            auto end = start;
            while (end < text.size() && levels[end] % 2 == levels[start] % 2) ++end;
            if (levels[start] % 2 == 0) {
                std::reverse(text.begin() + start, text.begin() + end);
            } else {
                for (auto i = start; i < end; ++i) {
                    if (const auto mirror = SBCodepointGetMirror(text[i])) text[i] = mirror;
                }
            }
            start = end;
        }
        int written = 0;
        for (const auto value : text) {
            if (value >= 0x10000) {
                output[written++] = static_cast<uint16_t>(0xd800 + ((value - 0x10000) >> 10));
                output[written++] = static_cast<uint16_t>(0xdc00 + ((value - 0x10000) & 0x3ff));
            } else {
                output[written++] = static_cast<uint16_t>(value);
            }
        }
        return written;
    } catch (...) {
        return 0;
    }
}
