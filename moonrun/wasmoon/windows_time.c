#include <moonbit.h>
#include <string.h>

#ifdef _WIN32
#ifndef _WIN32_WINNT
#define _WIN32_WINNT 0x0602
#endif
#include <windows.h>
#endif

MOONBIT_FFI_EXPORT int32_t moonrun_timezone_size(void) {
#ifdef _WIN32
  return sizeof(DYNAMIC_TIME_ZONE_INFORMATION);
#else
  return 0;
#endif
}

MOONBIT_FFI_EXPORT int32_t moonrun_timezone_capture(uint8_t *capture) {
#ifdef _WIN32
  DYNAMIC_TIME_ZONE_INFORMATION zone = {0};
  if (GetDynamicTimeZoneInformation(&zone) == TIME_ZONE_ID_INVALID)
    return GetLastError();
  memcpy(capture, &zone, sizeof(zone));
  return 0;
#else
  (void)capture;
  return -1;
#endif
}

// The guest receives only fixed-width fields. Native structures, including
// the registry key used for year queries, stay in the run-owned capture.
MOONBIT_FFI_EXPORT int32_t moonrun_timezone_query(const uint8_t *capture,
    int32_t query, uint32_t year, uint8_t *out, uint32_t capacity) {
#ifdef _WIN32
  DYNAMIC_TIME_ZONE_INFORMATION zone;
  memcpy(&zone, capture, sizeof(zone));
  if (query == 0) {
    uint32_t units = 0;
    while (units < 128 && zone.TimeZoneKeyName[units]) ++units;
    uint32_t size = units * 2, disabled = !!zone.DynamicDaylightTimeDisabled;
    if (capacity < 8 + size) return ERROR_INSUFFICIENT_BUFFER;
    memcpy(out, &disabled, 4);
    memcpy(out + 4, &size, 4);
    memcpy(out + 8, zone.TimeZoneKeyName, size);
  } else if (query == 1) {
    DWORD first, last;
    DWORD err = GetDynamicTimeZoneInformationEffectiveYears(&zone, &first, &last);
    if (err) return err;
    memcpy(out, &first, 4);
    memcpy(out + 4, &last, 4);
  } else {
    TIME_ZONE_INFORMATION rule;
    if (query == 2) {
      rule.Bias = zone.Bias;
      rule.StandardBias = zone.StandardBias;
      rule.DaylightBias = zone.DaylightBias;
      rule.StandardDate = zone.StandardDate;
      rule.DaylightDate = zone.DaylightDate;
    } else {
      if (year > 65535) return ERROR_INVALID_PARAMETER;
      if (!GetTimeZoneInformationForYear((USHORT)year, &zone, &rule))
        return GetLastError();
    }
    memcpy(out, &rule.Bias, 4);
    memcpy(out + 4, &rule.StandardBias, 4);
    memcpy(out + 8, &rule.DaylightBias, 4);
    memcpy(out + 12, &rule.StandardDate, 16);
    memcpy(out + 28, &rule.DaylightDate, 16);
  }
  return 0;
#else
  (void)capture; (void)query; (void)year; (void)out; (void)capacity;
  return -1;
#endif
}
