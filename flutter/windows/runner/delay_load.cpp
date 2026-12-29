#include <windows.h>

#include <delayimp.h>

#include <string>

// The core limits the search for libraries to the system folder, so the delay-loaded interface libraries
// have to be opened by their full path next to this program.
static FARPROC WINAPI LoadFromProgramFolder(unsigned reason, PDelayLoadInfo info) {
  if (reason != dliNotePreLoadLibrary) {
    return nullptr;
  }
  std::wstring path(32768, L'\0');
  path.resize(::GetModuleFileNameW(nullptr, path.data(), static_cast<DWORD>(path.size())));
  path.resize(path.find_last_of(L'\\') + 1);
  for (const char* c = info->szDll; *c; ++c) {
    path.push_back(static_cast<wchar_t>(*c));
  }
  return reinterpret_cast<FARPROC>(::LoadLibraryExW(
      path.c_str(), nullptr, LOAD_LIBRARY_SEARCH_DLL_LOAD_DIR | LOAD_LIBRARY_SEARCH_SYSTEM32));
}

extern "C" const PfnDliHook __pfnDliNotifyHook2 = LoadFromProgramFolder;
