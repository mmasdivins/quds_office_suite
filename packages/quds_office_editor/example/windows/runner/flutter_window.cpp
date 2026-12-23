#include "flutter_window.h"

#include <dwrite.h>
#include <flutter/method_channel.h>
#include <flutter/standard_method_codec.h>
#include <winrt/Windows.Foundation.h>
#include <winrt/Windows.Security.ExchangeActiveSyncProvisioning.h>
#include <wrl/client.h>

#include <chrono>
#include <optional>
#include <vector>

#include "flutter/generated_plugin_registrant.h"

#include "utils.h"

namespace {

using ExchangeSecurityPolicy = winrt::Windows::Security::
    ExchangeActiveSyncProvisioning::EasClientSecurityPolicy;

ExchangeSecurityPolicy ExchangeLockPolicy(int seconds) {
  ExchangeSecurityPolicy policy;
  policy.MaxInactivityTimeLock(std::chrono::seconds(seconds));
  return policy;
}

winrt::fire_and_forget ApplyExchangeLock(
    int seconds,
    std::unique_ptr<flutter::MethodResult<flutter::EncodableValue>> result) {
  const winrt::apartment_context platform_thread;
  bool applied = false;
  try {
    auto policy = ExchangeLockPolicy(seconds);
    if (!policy.CheckCompliance().Compliant()) {
      // Windows controls consent and applies the policy through its OS engine.
      co_await policy.ApplyAsync();
    }
    applied = true;
  } catch (const winrt::hresult_error&) {
    // The policy engine might be unavailable for this Windows installation.
  }
  co_await platform_thread;
  try {
    applied = applied && ExchangeLockPolicy(seconds).CheckCompliance().Compliant();
  } catch (const winrt::hresult_error&) {
    applied = false;
  }
  result->Success(flutter::EncodableValue(applied));
}

flutter::EncodableList AvailableFontFamilies() {
  using Microsoft::WRL::ComPtr;
  flutter::EncodableList names;
  ComPtr<IDWriteFactory> factory;
  ComPtr<IDWriteFontCollection> collection;
  if (FAILED(DWriteCreateFactory(
          DWRITE_FACTORY_TYPE_SHARED, __uuidof(IDWriteFactory),
          reinterpret_cast<IUnknown **>(factory.GetAddressOf()))) ||
      FAILED(factory->GetSystemFontCollection(&collection, TRUE))) {
    return names;
  }

  for (UINT32 i = 0; i < collection->GetFontFamilyCount(); ++i) {
    ComPtr<IDWriteFontFamily> family;
    ComPtr<IDWriteLocalizedStrings> strings;
    if (FAILED(collection->GetFontFamily(i, &family)) ||
        FAILED(family->GetFamilyNames(&strings))) {
      continue;
    }
    // Use the English family name when available so Office documents retain
    // names that can be resolved across different display languages.
    UINT32 index = 0;
    BOOL found = FALSE;
    if (FAILED(strings->FindLocaleName(L"en-us", &index, &found)) || !found) {
      index = 0;
    }
    UINT32 length = 0;
    if (FAILED(strings->GetStringLength(index, &length))) {
      continue;
    }
    std::vector<wchar_t> name(length + 1);
    if (SUCCEEDED(strings->GetString(index, name.data(), length + 1))) {
      names.emplace_back(Utf8FromUtf16(name.data()));
    }
  }
  return names;
}

}  // namespace

FlutterWindow::FlutterWindow(const flutter::DartProject& project)
    : project_(project) {}

FlutterWindow::~FlutterWindow() {}

bool FlutterWindow::OnCreate() {
  if (!Win32Window::OnCreate()) {
    return false;
  }

  RECT frame = GetClientArea();

  // The size here must match the window dimensions to avoid unnecessary surface
  // creation / destruction in the startup path.
  flutter_controller_ = std::make_unique<flutter::FlutterViewController>(
      frame.right - frame.left, frame.bottom - frame.top, project_);
  // Ensure that basic setup of the controller was successful.
  if (!flutter_controller_->engine() || !flutter_controller_->view()) {
    return false;
  }
  RegisterPlugins(flutter_controller_->engine());
  flutter::MethodChannel<flutter::EncodableValue> catalog(
      flutter_controller_->engine()->messenger(), "crispoffice/font-catalog",
      &flutter::StandardMethodCodec::GetInstance());
  catalog.SetMethodCallHandler([](const auto &call, auto result) {
    if (call.method_name() == "availableFamilies") {
      result->Success(flutter::EncodableValue(AvailableFontFamilies()));
    } else {
      result->NotImplemented();
    }
  });
  flutter::MethodChannel<flutter::EncodableValue> exchange_policy(
      flutter_controller_->engine()->messenger(), "crispoffice/exchange-policy",
      &flutter::StandardMethodCodec::GetInstance());
  exchange_policy.SetMethodCallHandler([](const auto& call, auto result) {
    const auto* seconds = call.arguments()
                              ? std::get_if<int32_t>(call.arguments())
                              : nullptr;
    if (seconds == nullptr || *seconds <= 0 || *seconds >= 9999) {
      result->Error("invalid_timeout");
      return;
    }
    if (call.method_name() == "applyInactivityLock") {
      ApplyExchangeLock(*seconds, std::move(result));
      return;
    }
    if (call.method_name() != "checkInactivityLock") {
      result->NotImplemented();
      return;
    }
    bool compliant = false;
    try {
      compliant = ExchangeLockPolicy(*seconds).CheckCompliance().Compliant();
    } catch (const winrt::hresult_error&) {
      // Unavailable Windows policy support is never considered compliant.
    }
    result->Success(flutter::EncodableValue(compliant));
  });
  SetChildContent(flutter_controller_->view()->GetNativeWindow());

  flutter_controller_->engine()->SetNextFrameCallback([&]() {
    this->Show();
  });

  // Flutter can complete the first frame before the "show window" callback is
  // registered. The following call ensures a frame is pending to ensure the
  // window is shown. It is a no-op if the first frame hasn't completed yet.
  flutter_controller_->ForceRedraw();

  return true;
}

void FlutterWindow::OnDestroy() {
  if (flutter_controller_) {
    flutter_controller_ = nullptr;
  }

  Win32Window::OnDestroy();
}

LRESULT
FlutterWindow::MessageHandler(HWND hwnd, UINT const message,
                              WPARAM const wparam,
                              LPARAM const lparam) noexcept {
  // Give Flutter, including plugins, an opportunity to handle window messages.
  if (flutter_controller_) {
    std::optional<LRESULT> result =
        flutter_controller_->HandleTopLevelWindowProc(hwnd, message, wparam,
                                                      lparam);
    if (result) {
      return *result;
    }
  }

  switch (message) {
    case WM_FONTCHANGE:
      flutter_controller_->engine()->ReloadSystemFonts();
      break;
  }

  return Win32Window::MessageHandler(hwnd, message, wparam, lparam);
}
