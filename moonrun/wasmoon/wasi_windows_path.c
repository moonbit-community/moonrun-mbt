#ifdef _WIN32
#include <moonbit.h>
#include <windows.h>
#include <string.h>

MOONBIT_FFI_EXPORT moonbit_bytes_t moonrun_windows_full_path(const unsigned char *path) {
  DWORD size = GetFullPathNameW((LPCWSTR)path, 0, NULL, NULL);
  if (!size || size > 32768) return moonbit_make_bytes(0, 0);
  moonbit_bytes_t buffer = moonbit_make_bytes(size * sizeof(WCHAR), 0);
  DWORD used = GetFullPathNameW((LPCWSTR)path, size, (LPWSTR)buffer, NULL);
  if (!used || used >= size) {
    moonbit_decref(buffer);
    return moonbit_make_bytes(0, 0);
  }
  moonbit_bytes_t result = moonbit_make_bytes(used * sizeof(WCHAR), 0);
  memcpy(result, buffer, used * sizeof(WCHAR));
  moonbit_decref(buffer);
  return result;
}
#endif
