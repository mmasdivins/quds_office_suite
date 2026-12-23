// Checks MailRtlText.cpp against the pinned CrispEmbed runtime.
#include <cstdint>
#include <iostream>
#include <string>

extern "C" int crispoffice_ocr_logical_rtl(const uint16_t *, int, uint16_t *, int);

int main() {
    // Visual left-to-right order, and the expected logical order.
    const std::u16string cases[][2] = {
        {u"ديدج", u"جديد"},
        {u"طقف 15 kg رعسلا", u"السعر 15 kg فقط"},
        {u"ءاسم 10:30 ةعاسلا", u"الساعة 10:30 مساء"},
        {u"رخآ [1] صن (لاثم)", u"(مثال) نص [1] آخر"},
        {u"نم %50 ةبسن", u"نسبة 50% من"},
        {u"דבלב ₪ 20 ריחמ", u"מחיר 20 ₪ בלבד"},
    };
    int failures = 0;
    for (const auto &[visual, logical] : cases) {
        uint16_t output[256];
        const int count = crispoffice_ocr_logical_rtl(
            reinterpret_cast<const uint16_t *>(visual.data()),
            static_cast<int>(visual.size()), output, 256);
        if (std::u16string(output, output + count) != logical) {
            std::cerr << "case " << &visual - &cases[0][0] << " differs\n";
            ++failures;
        }
    }
    return failures;
}
