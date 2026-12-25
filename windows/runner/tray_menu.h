#ifndef RUNNER_TRAY_MENU_H_
#define RUNNER_TRAY_MENU_H_

#include <windows.h>

#include <functional>
#include <string>

class TrayMenuWindow {
public:
  using ActionCallback = std::function<void(const std::string &)>;

  explicit TrayMenuWindow(ActionCallback on_action);
  ~TrayMenuWindow();

  TrayMenuWindow(const TrayMenuWindow &) = delete;
  TrayMenuWindow &operator=(const TrayMenuWindow &) = delete;

  void Show(bool connected, bool connecting, bool global_mode,
            const std::string &node_name, HWND owner);

private:
  static LRESULT CALLBACK WindowProc(HWND window, UINT message, WPARAM wparam,
                                     LPARAM lparam);
  LRESULT HandleMessage(UINT message, WPARAM wparam, LPARAM lparam);
  bool RegisterWindowClass();
  bool CreatePopupWindow();
  void Render();
  void Destroy();
  void DispatchAction(const std::string &action);
  int HitTestRow(int y) const;

  HWND window_ = nullptr;
  ActionCallback on_action_;
  std::string node_name_;
  std::string toggle_label_;
  std::string mode_label_;
  std::string status_label_;
  bool connected_ = false;
  bool connecting_ = false;
  bool global_mode_ = false;
  bool tracking_mouse_ = false;
  int hovered_row_ = -1;
  float scale_ = 1.0f;
  int width_ = 300;
  int height_ = 270;
};

#endif // RUNNER_TRAY_MENU_H_
