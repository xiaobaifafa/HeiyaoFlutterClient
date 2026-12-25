#include <flutter/dart_project.h>
#include <flutter/flutter_view_controller.h>
#include <windows.h>

#include <string>

#include "flutter_window.h"
#include "utils.h"

namespace {
std::string EncodeUtf16Base64(const std::wstring& value) {
  static constexpr char alphabet[] =
      "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/";
  std::string bytes;
  bytes.reserve(value.size() * 2);
  for (wchar_t ch : value) {
    bytes.push_back(static_cast<char>(ch & 0xff));
    bytes.push_back(static_cast<char>((ch >> 8) & 0xff));
  }
  std::string encoded;
  for (size_t i = 0; i < bytes.size(); i += 3) {
    const unsigned int a = static_cast<unsigned char>(bytes[i]);
    const unsigned int b = i + 1 < bytes.size()
                               ? static_cast<unsigned char>(bytes[i + 1])
                               : 0;
    const unsigned int c = i + 2 < bytes.size()
                               ? static_cast<unsigned char>(bytes[i + 2])
                               : 0;
    const unsigned int triple = (a << 16) | (b << 8) | c;
    encoded.push_back(alphabet[(triple >> 18) & 0x3f]);
    encoded.push_back(alphabet[(triple >> 12) & 0x3f]);
    encoded.push_back(i + 1 < bytes.size() ? alphabet[(triple >> 6) & 0x3f]
                                           : '=');
    encoded.push_back(i + 2 < bytes.size() ? alphabet[triple & 0x3f] : '=');
  }
  return encoded;
}

void StartProxyRecoveryWatchdog(DWORD parent_pid) {
  wchar_t windows_dir[MAX_PATH] = {};
  if (::GetWindowsDirectoryW(windows_dir, MAX_PATH) == 0) return;
  const std::wstring powershell =
      std::wstring(windows_dir) +
      L"\\System32\\WindowsPowerShell\\v1.0\\powershell.exe";
  const std::wstring script =
      L"$parent=" + std::to_wstring(parent_pid) +
      L"; while (Get-Process -Id $parent -ErrorAction SilentlyContinue) "
      L"{ Start-Sleep -Milliseconds 500 }; "
      L"$f=Join-Path $env:LOCALAPPDATA 'HeiyaoNetwork\\proxy-backup.json'; "
      L"if(Test-Path $f) { $j=Get-Content -Raw $f | ConvertFrom-Json; "
      L"$k='HKCU:\\Software\\Microsoft\\Windows\\CurrentVersion\\Internet Settings'; "
      L"foreach($n in @('ProxyEnable','ProxyServer','ProxyOverride','AutoConfigURL','AutoDetect')) { "
      L"$e=$j.$n; if($e.exists) { $t=if($n -in @('ProxyEnable','AutoDetect')){'DWord'}else{'String'}; "
      L"New-ItemProperty -Path $k -Name $n -PropertyType $t -Value $e.value -Force | Out-Null } "
      L"else { Remove-ItemProperty -Path $k -Name $n -ErrorAction SilentlyContinue } }; "
      L"Add-Type -Namespace Native -Name WinInet -MemberDefinition "
      L"'[DllImport(\"wininet.dll\")] public static extern bool InternetSetOption(IntPtr h,int o,IntPtr b,int l);'; "
      L"[Native.WinInet]::InternetSetOption([IntPtr]::Zero,39,[IntPtr]::Zero,0)|Out-Null; "
      L"[Native.WinInet]::InternetSetOption([IntPtr]::Zero,37,[IntPtr]::Zero,0)|Out-Null; "
      L"Remove-Item $f -Force }";
  const std::string encoded_ascii = EncodeUtf16Base64(script);
  const std::wstring encoded(encoded_ascii.begin(), encoded_ascii.end());
  std::wstring command = L"\"" + powershell + L"\" -NoProfile -NonInteractive "
                         L"-WindowStyle Hidden -EncodedCommand " + encoded;
  STARTUPINFOW startup = {};
  startup.cb = sizeof(startup);
  PROCESS_INFORMATION process = {};
  if (::CreateProcessW(powershell.c_str(), command.data(), nullptr, nullptr, FALSE,
                       CREATE_NO_WINDOW | CREATE_BREAKAWAY_FROM_JOB, nullptr,
                       nullptr, &startup, &process)) {
    ::CloseHandle(process.hThread);
    ::CloseHandle(process.hProcess);
  }
}

// Keep child processes such as heiyao-core.exe in a Windows job. Windows closes
// the job handle when this app exits and terminates any remaining children.
HANDLE CreateChildProcessJob() {
  HANDLE job = ::CreateJobObjectW(nullptr, nullptr);
  if (job == nullptr) return nullptr;

  JOBOBJECT_EXTENDED_LIMIT_INFORMATION limits{};
  limits.BasicLimitInformation.LimitFlags =
      JOB_OBJECT_LIMIT_KILL_ON_JOB_CLOSE | JOB_OBJECT_LIMIT_BREAKAWAY_OK;
  if (!::SetInformationJobObject(job, JobObjectExtendedLimitInformation,
                                 &limits, sizeof(limits)) ||
      !::AssignProcessToJobObject(job, ::GetCurrentProcess())) {
    ::CloseHandle(job);
    return nullptr;
  }
  return job;
}
}  // namespace

int APIENTRY wWinMain(_In_ HINSTANCE instance, _In_opt_ HINSTANCE prev,
                      _In_ wchar_t *command_line, _In_ int show_command) {
  // Attach to console when present (e.g., 'flutter run') or create a
  // new console when running with a debugger.
  if (!::AttachConsole(ATTACH_PARENT_PROCESS) && ::IsDebuggerPresent()) {
    CreateAndAttachConsole();
  }

  // Initialize COM, so that it is available for use in the library and/or
  // plugins.
  // Retain this handle for the process lifetime. Closing the app kills children.
  const HANDLE child_process_job = CreateChildProcessJob();
  (void)child_process_job;
  StartProxyRecoveryWatchdog(::GetCurrentProcessId());
  ::CoInitializeEx(nullptr, COINIT_APARTMENTTHREADED);

  flutter::DartProject project(L"data");

  std::vector<std::string> command_line_arguments =
      GetCommandLineArguments();

  project.set_dart_entrypoint_arguments(std::move(command_line_arguments));

  FlutterWindow window(project);
  Win32Window::Point origin(10, 10);
  Win32Window::Size size(1280, 720);
  if (!window.Create(L"黑曜加速器", origin, size)) {
    return EXIT_FAILURE;
  }
  window.SetQuitOnClose(true);

  ::MSG msg;
  while (::GetMessage(&msg, nullptr, 0, 0)) {
    ::TranslateMessage(&msg);
    ::DispatchMessage(&msg);
  }

  ::CoUninitialize();
  return EXIT_SUCCESS;
}


