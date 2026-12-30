#ifndef QUALIA_FRAME_TIME_H_
#define QUALIA_FRAME_TIME_H_

#include <cstdint>

namespace qualia {
// GTK 3 can keep reporting its 60 Hz fallback on a faster Wayland output.
// GdkMonitor reports millihertz. Prefer actual frame callbacks when possible.
inline int64_t monitor_period(int64_t gtk_interval, int refresh_mhz) {
  if (refresh_mhz <= 60000 || refresh_mhz > 1000000 ||
      (gtk_interval > 0 && (gtk_interval < 16660 || gtk_interval > 16670))) {
    return 0;
  }
  return (1000000000LL + refresh_mhz / 2) / refresh_mhz;
}

inline int64_t next_frame(int64_t now, int64_t previous, int64_t period) {
  if (previous <= 0 || now - previous > period * 2) return now;
  return previous + period > now ? previous + period : now;
}

struct FrameTime {
  uint64_t start;
  uint64_t target;
};

// GTK timestamps are monotonic microseconds; Flutter uses monotonic nanoseconds.
// Sample both clocks at delivery, rather than assuming identical clock epochs.
inline FrameTime frame_time(uint64_t engine_now,
                            int64_t gtk_now,
                            int64_t gtk_frame,
                            int64_t gtk_target,
                            int64_t interval) {
  if (interval <= 0) interval = 16667;  // Only for unavailable refresh info.
  const int64_t age = gtk_now > gtk_frame ? gtk_now - gtk_frame : 0;
  const uint64_t age_ns = static_cast<uint64_t>(age) * 1000;
  const uint64_t start = age_ns < engine_now ? engine_now - age_ns : 0;
  const int64_t remaining = gtk_target > gtk_now ? gtk_target - gtk_now : interval;
  return {start, engine_now + static_cast<uint64_t>(remaining) * 1000};
}
}  // namespace qualia
#endif
