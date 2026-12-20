#include <windows.h>
#include <string>
#include <vector>

// GUI-subsystem relay: the child inherits Dart's pipes but no console window.
int WINAPI wWinMain(HINSTANCE, HINSTANCE, PWSTR, int) {
  const wchar_t* command = GetCommandLineW();
  if (*command == L'"') {
    ++command;
    while (*command && *command != L'"') ++command;
    if (*command) ++command;
  } else {
    while (*command && *command != L' ' && *command != L'\t') ++command;
  }
  while (*command == L' ' || *command == L'\t') ++command;
  if (!*command) return 2;

  std::wstring args(command);
  std::vector<wchar_t> mutable_args(args.begin(), args.end());
  mutable_args.push_back(L'\0');
  STARTUPINFOW startup{};
  startup.cb = sizeof(startup);
  startup.dwFlags = STARTF_USESTDHANDLES | STARTF_USESHOWWINDOW;
  startup.wShowWindow = SW_HIDE;
  startup.hStdInput = GetStdHandle(STD_INPUT_HANDLE);
  startup.hStdOutput = GetStdHandle(STD_OUTPUT_HANDLE);
  startup.hStdError = GetStdHandle(STD_ERROR_HANDLE);
  PROCESS_INFORMATION process{};
  if (!CreateProcessW(nullptr, mutable_args.data(), nullptr, nullptr, TRUE,
                      CREATE_NO_WINDOW | CREATE_SUSPENDED, nullptr, nullptr, &startup, &process)) {
    const char message[] = "Failed to start the helper process.\n";
    DWORD written = 0;
    WriteFile(startup.hStdError, message, sizeof(message) - 1, &written, nullptr);
    return 127;
  }
  HANDLE job = CreateJobObjectW(nullptr, nullptr);
  if (job != nullptr) {
    JOBOBJECT_EXTENDED_LIMIT_INFORMATION info{};
    info.BasicLimitInformation.LimitFlags = JOB_OBJECT_LIMIT_KILL_ON_JOB_CLOSE;
    if (!SetInformationJobObject(job, JobObjectExtendedLimitInformation, &info, sizeof(info)) ||
        !AssignProcessToJobObject(job, process.hProcess)) {
      CloseHandle(job);
      job = nullptr;
    }
  }
  ResumeThread(process.hThread);
  CloseHandle(process.hThread);
  WaitForSingleObject(process.hProcess, INFINITE);
  DWORD exit_code = 1;
  GetExitCodeProcess(process.hProcess, &exit_code);
  CloseHandle(process.hProcess);
  if (job != nullptr) CloseHandle(job);
  return static_cast<int>(exit_code);
}
