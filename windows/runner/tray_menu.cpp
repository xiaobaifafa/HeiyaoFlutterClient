#include "tray_menu.h"

#include <algorithm>

#if defined(NOMINMAX)
#define min(a, b) ((std::min)((a), (b)))
#define max(a, b) ((std::max)((a), (b)))
#define HEIYAO_UNDEF_GDIPLUS_MINMAX
#endif
#pragma warning(push)
#pragma warning(disable : 4458)
#include <gdiplus.h>
#pragma warning(pop)
#if defined(HEIYAO_UNDEF_GDIPLUS_MINMAX)
#undef min
#undef max
#undef HEIYAO_UNDEF_GDIPLUS_MINMAX
#endif
#include <windowsx.h>

#include <cstring>
#include <memory>
#include <mutex>
#include <utility>
#include <vector>

namespace {
constexpr wchar_t kWindowClassName[] = L"HeiyaoFloatingTrayMenu";
constexpr UINT kDismissMessage = WM_APP + 11;

ULONG_PTR GdiplusToken() {
  static ULONG_PTR token = 0;
  static std::once_flag initialized;
  std::call_once(initialized, [] {
    Gdiplus::GdiplusStartupInput input;
    Gdiplus::GdiplusStartup(&token, &input, nullptr);
  });
  return token;
}

std::wstring Utf8ToWide(const std::string &value) {
  if (value.empty())
    return L"";
  const int length =
      MultiByteToWideChar(CP_UTF8, 0, value.c_str(), -1, nullptr, 0);
  if (length <= 1)
    return L"";
  std::wstring result(static_cast<size_t>(length), L'\0');
  MultiByteToWideChar(CP_UTF8, 0, value.c_str(), -1, result.data(), length);
  result.resize(static_cast<size_t>(length - 1));
  return result;
}

void AddRoundedRectangle(Gdiplus::GraphicsPath *path,
                         const Gdiplus::RectF &rect, float radius) {
  const float diameter = radius * 2.0f;
  path->Reset();
  path->AddArc(rect.X, rect.Y, diameter, diameter, 180.0f, 90.0f);
  path->AddArc(rect.GetRight() - diameter, rect.Y, diameter, diameter, 270.0f,
               90.0f);
  path->AddArc(rect.GetRight() - diameter, rect.GetBottom() - diameter,
               diameter, diameter, 0.0f, 90.0f);
  path->AddArc(rect.X, rect.GetBottom() - diameter, diameter, diameter, 90.0f,
               90.0f);
  path->CloseFigure();
}

void DrawRoundedRectangle(Gdiplus::Graphics *graphics,
                          const Gdiplus::RectF &rect, float radius,
                          Gdiplus::Brush *brush) {
  Gdiplus::GraphicsPath path;
  AddRoundedRectangle(&path, rect, radius);
  graphics->FillPath(brush, &path);
}

void DrawGdiText(
    Gdiplus::Graphics *graphics, const std::wstring &value, Gdiplus::Font *font,
    const Gdiplus::RectF &bounds, const Gdiplus::Color &color,
    Gdiplus::StringAlignment alignment = Gdiplus::StringAlignmentNear) {
  Gdiplus::SolidBrush brush(color);
  Gdiplus::StringFormat format;
  format.SetAlignment(alignment);
  format.SetLineAlignment(Gdiplus::StringAlignmentCenter);
  format.SetTrimming(Gdiplus::StringTrimmingEllipsisCharacter);
  format.SetFormatFlags(Gdiplus::StringFormatFlagsNoWrap);
  graphics->DrawString(value.c_str(), -1, font, bounds, &format, &brush);
}
} // namespace

TrayMenuWindow::TrayMenuWindow(ActionCallback on_action)
    : on_action_(std::move(on_action)) {
  (void)GdiplusToken();
  RegisterWindowClass();
}

TrayMenuWindow::~TrayMenuWindow() { Destroy(); }

void TrayMenuWindow::Show(bool connected, bool connecting, bool global_mode,
                          const std::string &node_name, HWND owner) {
  connected_ = connected;
  connecting_ = connecting;
  global_mode_ = global_mode;
  node_name_ = node_name.empty() ? "未选择线路" : node_name;
  status_label_ = connecting_ ? "连接中" : (connected_ ? "已连接" : "未连接");
  toggle_label_ =
      connecting_ ? "正在连接…" : (connected_ ? "断开连接" : "一键连接");
  mode_label_ = global_mode_ ? "切换至规则模式" : "切换至全局模式";

  UINT dpi = owner != nullptr ? GetDpiForWindow(owner) : GetDpiForSystem();
  if (dpi == 0)
    dpi = 96;
  scale_ = static_cast<float>(dpi) / 96.0f;
  width_ = static_cast<int>(300.0f * scale_);
  height_ = static_cast<int>(270.0f * scale_);

  if (!CreatePopupWindow())
    return;
  hovered_row_ = -1;
  Render();

  POINT cursor{};
  GetCursorPos(&cursor);
  MONITORINFO monitor_info{};
  monitor_info.cbSize = sizeof(monitor_info);
  HMONITOR monitor = MonitorFromPoint(cursor, MONITOR_DEFAULTTONEAREST);
  if (monitor == nullptr || !GetMonitorInfoW(monitor, &monitor_info)) {
    Destroy();
    return;
  }
  const RECT work = monitor_info.rcWork;

  int x = cursor.x - width_ + static_cast<int>(18.0f * scale_);
  const int work_middle = (work.top + work.bottom) / 2;
  int y = cursor.y > work_middle
              ? cursor.y - height_ - static_cast<int>(8.0f * scale_)
              : cursor.y + static_cast<int>(8.0f * scale_);
  const int work_left = static_cast<int>(work.left);
  const int work_top = static_cast<int>(work.top);
  const int work_right = static_cast<int>(work.right);
  const int work_bottom = static_cast<int>(work.bottom);
  x = std::clamp(x, work_left, std::max(work_left, work_right - width_));
  y = std::clamp(y, work_top, std::max(work_top, work_bottom - height_));

  SetWindowPos(window_, HWND_TOPMOST, x, y, width_, height_, SWP_SHOWWINDOW);
  ShowWindow(window_, SW_SHOWNORMAL);
  SetForegroundWindow(window_);
  SetActiveWindow(window_);
  SetFocus(window_);
}

bool TrayMenuWindow::RegisterWindowClass() {
  static bool registered = false;
  if (registered)
    return true;
  WNDCLASSEXW window_class{};
  window_class.cbSize = sizeof(window_class);
  window_class.lpfnWndProc = TrayMenuWindow::WindowProc;
  window_class.hInstance = GetModuleHandleW(nullptr);
  window_class.hCursor = LoadCursorW(nullptr, IDC_ARROW);
  window_class.lpszClassName = kWindowClassName;
  if (RegisterClassExW(&window_class) == 0 &&
      GetLastError() != ERROR_CLASS_ALREADY_EXISTS) {
    return false;
  }
  registered = true;
  return true;
}

bool TrayMenuWindow::CreatePopupWindow() {
  if (window_ != nullptr && IsWindow(window_)) {
    return true;
  }
  window_ = CreateWindowExW(WS_EX_TOOLWINDOW | WS_EX_TOPMOST | WS_EX_LAYERED,
                            kWindowClassName, L"黑曜加速器", WS_POPUP, 0, 0,
                            width_, height_, nullptr, nullptr,
                            GetModuleHandleW(nullptr), this);
  return window_ != nullptr;
}

LRESULT CALLBACK TrayMenuWindow::WindowProc(HWND window, UINT message,
                                            WPARAM wparam, LPARAM lparam) {
  TrayMenuWindow *menu = reinterpret_cast<TrayMenuWindow *>(
      GetWindowLongPtrW(window, GWLP_USERDATA));
  if (message == WM_NCCREATE) {
    const auto *create = reinterpret_cast<const CREATESTRUCTW *>(lparam);
    menu = static_cast<TrayMenuWindow *>(create->lpCreateParams);
    menu->window_ = window;
    SetWindowLongPtrW(window, GWLP_USERDATA, reinterpret_cast<LONG_PTR>(menu));
  }
  if (menu == nullptr)
    return DefWindowProcW(window, message, wparam, lparam);
  if (message == WM_NCDESTROY) {
    SetWindowLongPtrW(window, GWLP_USERDATA, 0);
    menu->window_ = nullptr;
    return DefWindowProcW(window, message, wparam, lparam);
  }
  return menu->HandleMessage(message, wparam, lparam);
}

LRESULT TrayMenuWindow::HandleMessage(UINT message, WPARAM wparam,
                                      LPARAM lparam) {
  switch (message) {
  case WM_ACTIVATE:
    if (LOWORD(wparam) == WA_INACTIVE) {
      PostMessageW(window_, kDismissMessage, 0, 0);
    }
    return 0;
  case WM_KILLFOCUS:
    PostMessageW(window_, kDismissMessage, 0, 0);
    return 0;
  case kDismissMessage:
    Destroy();
    return 0;
  case WM_MOUSEMOVE: {
    if (!tracking_mouse_) {
      TRACKMOUSEEVENT tracking{};
      tracking.cbSize = sizeof(tracking);
      tracking.dwFlags = TME_LEAVE;
      tracking.hwndTrack = window_;
      tracking_mouse_ = TrackMouseEvent(&tracking) != FALSE;
    }
    const int next = HitTestRow(GET_Y_LPARAM(lparam));
    if (next != hovered_row_) {
      hovered_row_ = next;
      Render();
    }
    return 0;
  }
  case WM_MOUSELEAVE:
    tracking_mouse_ = false;
    if (hovered_row_ != -1) {
      hovered_row_ = -1;
      Render();
    }
    return 0;
  case WM_LBUTTONUP: {
    const int row = HitTestRow(GET_Y_LPARAM(lparam));
    std::string action;
    switch (row) {
    case 0:
      if (!connecting_)
        action = "toggle";
      break;
    case 1:
      action = "mode";
      break;
    case 2:
      action = "show";
      break;
    case 3:
      action = "quit";
      break;
    default:
      break;
    }
    Destroy();
    if (!action.empty())
      DispatchAction(action);
    return 0;
  }
  case WM_ERASEBKGND:
    return 1;
  case WM_CLOSE:
    Destroy();
    return 0;
  default:
    return DefWindowProcW(window_, message, wparam, lparam);
  }
}

int TrayMenuWindow::HitTestRow(int y) const {
  const float logical_y = static_cast<float>(y) / scale_;
  if (logical_y >= 66.0f && logical_y < 106.0f)
    return 0;
  if (logical_y >= 106.0f && logical_y < 146.0f)
    return 1;
  if (logical_y >= 146.0f && logical_y < 186.0f)
    return 2;
  if (logical_y >= 198.0f && logical_y < 238.0f)
    return 3;
  return -1;
}

void TrayMenuWindow::Render() {
  if (window_ == nullptr)
    return;
  const int width = width_;
  const int height = height_;
  Gdiplus::Bitmap bitmap(width, height, PixelFormat32bppPARGB);
  Gdiplus::Graphics graphics(&bitmap);
  graphics.SetSmoothingMode(Gdiplus::SmoothingModeAntiAlias);
  graphics.SetPixelOffsetMode(Gdiplus::PixelOffsetModeHighQuality);
  graphics.SetTextRenderingHint(Gdiplus::TextRenderingHintAntiAliasGridFit);
  graphics.Clear(Gdiplus::Color(0, 0, 0, 0));

  const float s = scale_;
  const Gdiplus::RectF card(9.0f * s, 7.0f * s, 282.0f * s, 254.0f * s);
  Gdiplus::GraphicsPath path;
  for (int step = 8; step >= 1; --step) {
    const BYTE alpha = static_cast<BYTE>(3 + (9 - step) * 2);
    Gdiplus::SolidBrush shadow(Gdiplus::Color(alpha, 26, 39, 58));
    Gdiplus::RectF shadow_rect(
        card.X - step * .45f * s, card.Y + step * .65f * s,
        card.Width + step * .9f * s, card.Height + step * .6f * s);
    AddRoundedRectangle(&path, shadow_rect, 12.0f * s + step * .5f * s);
    graphics.FillPath(&shadow, &path);
  }

  Gdiplus::SolidBrush white(Gdiplus::Color(255, 255, 255, 255));
  AddRoundedRectangle(&path, card, 12.0f * s);
  graphics.FillPath(&white, &path);
  Gdiplus::Pen border(Gdiplus::Color(255, 229, 231, 235), 1.0f * s);
  graphics.DrawPath(&border, &path);

  const std::vector<Gdiplus::RectF> rows = {
      Gdiplus::RectF(17.0f * s, 66.0f * s, 266.0f * s, 40.0f * s),
      Gdiplus::RectF(17.0f * s, 106.0f * s, 266.0f * s, 40.0f * s),
      Gdiplus::RectF(17.0f * s, 146.0f * s, 266.0f * s, 40.0f * s),
      Gdiplus::RectF(17.0f * s, 198.0f * s, 266.0f * s, 40.0f * s),
  };
  if (hovered_row_ >= 0 && hovered_row_ < static_cast<int>(rows.size())) {
    Gdiplus::SolidBrush hover(Gdiplus::Color(255, 241, 245, 249));
    DrawRoundedRectangle(&graphics, rows[hovered_row_], 8.0f * s, &hover);
  }

  Gdiplus::FontFamily preferred_family(L"Microsoft YaHei UI");
  Gdiplus::FontFamily fallback_family(L"Microsoft YaHei");
  const Gdiplus::FontFamily *family =
      preferred_family.GetLastStatus() == Gdiplus::Ok ? &preferred_family
                                                      : &fallback_family;
  Gdiplus::Font status_font(family, 11.0f * s, Gdiplus::FontStyleBold,
                            Gdiplus::UnitPixel);
  Gdiplus::Font item_font(family, 12.0f * s, Gdiplus::FontStyleRegular,
                          Gdiplus::UnitPixel);
  Gdiplus::Font exit_font(family, 12.0f * s, Gdiplus::FontStyleRegular,
                          Gdiplus::UnitPixel);

  const Gdiplus::Color state_color =
      connected_ ? Gdiplus::Color(255, 16, 185, 129)
                 : (connecting_ ? Gdiplus::Color(255, 37, 99, 235)
                                : Gdiplus::Color(255, 148, 163, 184));
  Gdiplus::SolidBrush dot(state_color);
  graphics.FillEllipse(&dot, 23.0f * s, 24.0f * s, 8.0f * s, 8.0f * s);
  DrawGdiText(&graphics, Utf8ToWide(status_label_), &status_font,
              Gdiplus::RectF(37.0f * s, 13.0f * s, 245.0f * s, 17.0f * s),
              Gdiplus::Color(255, 23, 32, 51));
  DrawGdiText(&graphics, Utf8ToWide(node_name_), &item_font,
              Gdiplus::RectF(37.0f * s, 31.0f * s, 245.0f * s, 16.0f * s),
              Gdiplus::Color(255, 100, 116, 139));

  Gdiplus::Pen divider(Gdiplus::Color(255, 229, 231, 235), 1.0f * s);
  graphics.DrawLine(&divider, 22.0f * s, 60.0f * s, 278.0f * s, 60.0f * s);
  graphics.DrawLine(&divider, 22.0f * s, 192.0f * s, 278.0f * s, 192.0f * s);
  const Gdiplus::Color text_color(255, 31, 41, 55);
  DrawGdiText(&graphics, Utf8ToWide(toggle_label_), &item_font,
              Gdiplus::RectF(29.0f * s, 66.0f * s, 240.0f * s, 40.0f * s),
              connecting_ ? Gdiplus::Color(255, 148, 163, 184) : text_color);
  DrawGdiText(&graphics, Utf8ToWide(mode_label_), &item_font,
              Gdiplus::RectF(29.0f * s, 106.0f * s, 240.0f * s, 40.0f * s),
              text_color);
  DrawGdiText(&graphics, L"显示主窗口", &item_font,
              Gdiplus::RectF(29.0f * s, 146.0f * s, 240.0f * s, 40.0f * s),
              text_color);
  DrawGdiText(&graphics, L"退出黑曜加速器", &exit_font,
              Gdiplus::RectF(29.0f * s, 198.0f * s, 240.0f * s, 40.0f * s),
              Gdiplus::Color(255, 220, 38, 38));

  Gdiplus::BitmapData locked{};
  Gdiplus::Rect lock_rect(0, 0, width, height);
  if (bitmap.LockBits(&lock_rect, Gdiplus::ImageLockModeRead,
                      PixelFormat32bppPARGB, &locked) != Gdiplus::Ok) {
    return;
  }

  BITMAPINFO info{};
  info.bmiHeader.biSize = sizeof(BITMAPINFOHEADER);
  info.bmiHeader.biWidth = width;
  info.bmiHeader.biHeight = -height;
  info.bmiHeader.biPlanes = 1;
  info.bmiHeader.biBitCount = 32;
  info.bmiHeader.biCompression = BI_RGB;
  void *pixel_data = nullptr;
  HDC screen = GetDC(nullptr);
  HDC memory = CreateCompatibleDC(screen);
  HBITMAP dib =
      CreateDIBSection(screen, &info, DIB_RGB_COLORS, &pixel_data, nullptr, 0);
  if (dib != nullptr && pixel_data != nullptr && memory != nullptr) {
    const size_t row_bytes = static_cast<size_t>(width) * 4;
    auto *destination = static_cast<unsigned char *>(pixel_data);
    auto *source = static_cast<unsigned char *>(locked.Scan0);
    for (int row = 0; row < height; ++row) {
      const auto *source_row =
          locked.Stride >= 0 ? source + row * locked.Stride
                             : source + (height - 1 - row) * -locked.Stride;
      std::memcpy(destination + row * row_bytes, source_row, row_bytes);
    }
    HGDIOBJ previous = SelectObject(memory, dib);
    POINT destination_point{};
    RECT window_rect{};
    GetWindowRect(window_, &window_rect);
    destination_point.x = window_rect.left;
    destination_point.y = window_rect.top;
    POINT source_point{0, 0};
    SIZE size{width, height};
    BLENDFUNCTION blend{AC_SRC_OVER, 0, 255, AC_SRC_ALPHA};
    UpdateLayeredWindow(window_, screen, &destination_point, &size, memory,
                        &source_point, 0, &blend, ULW_ALPHA);
    SelectObject(memory, previous);
  }
  bitmap.UnlockBits(&locked);
  if (dib != nullptr)
    DeleteObject(dib);
  if (memory != nullptr)
    DeleteDC(memory);
  if (screen != nullptr)
    ReleaseDC(nullptr, screen);
}

void TrayMenuWindow::Destroy() {
  if (window_ != nullptr && IsWindow(window_)) {
    DestroyWindow(window_);
  }
}

void TrayMenuWindow::DispatchAction(const std::string &action) {
  if (on_action_)
    on_action_(action);
}
