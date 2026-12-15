#include <moonbit.h>
#include <stdint.h>

#ifdef _WIN32
#include <windows.h>
#else
#include <sys/stat.h>
#include <unistd.h>
#endif

/* Cached artifacts contain native code. Reject a redirected cache directory
 * and, on Unix, a directory owned by or accessible to another user. */
MOONBIT_FFI_EXPORT int32_t moonrun_cli_cache_directory(const uint8_t *path) {
#ifdef _WIN32
  DWORD attrs = GetFileAttributesW((LPCWSTR)path);
  return attrs != INVALID_FILE_ATTRIBUTES && (attrs & FILE_ATTRIBUTE_DIRECTORY) &&
         !(attrs & FILE_ATTRIBUTE_REPARSE_POINT);
#else
  struct stat st;
  return lstat((const char *)path, &st) == 0 && S_ISDIR(st.st_mode) &&
         st.st_uid == geteuid() && !(st.st_mode & 0077);
#endif
}
